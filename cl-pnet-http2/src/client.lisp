(in-package #:cl-pnet-http2)

;;; ---- State ----

(defparameter +h2-connection-preface+
  (map '(simple-array (unsigned-byte 8) (*)) #'char-code
       (format nil "PRI * HTTP/2.0~C~C~C~CSM~C~C~C~C"
               #\Return #\Linefeed #\Return #\Linefeed
               #\Return #\Linefeed #\Return #\Linefeed))
  "RFC 9113 section 3.4 connection preface, as octets.
Built from characters because a backslash-r in a Lisp string literal is the
letter r, not a carriage return: writing the preface as \"PRI * HTTP/2.0\\r\\n\"
sends rnrn and no server ever sees the end of the preface.")

(defstruct h2-state
  connection
  (stream-id 1)
  (encoder (make-hpack-encoder))
  (decoder (make-hpack-decoder))
  (response-buffer (make-array 0 :element-type '(unsigned-byte 8) :fill-pointer 0 :adjustable t))
  (headers-buffer (make-array 0 :element-type '(unsigned-byte 8) :fill-pointer 0 :adjustable t))
  (end-headers-p nil)
  (response-status nil)
  (response-headers nil)
  (response-body (make-array 0 :element-type '(unsigned-byte 8) :fill-pointer 0 :adjustable t))
  (end-stream-p nil)
  (delivered-p nil)
  (on-response nil)
  (on-error nil)
  (timer nil))

;;; ---- Helpers ----

(defun %buffer-append (buf data)
  (loop for b across data do (vector-push-extend b buf)))

(defun %deliver (state)
  (unless (h2-state-delivered-p state)
    (setf (h2-state-delivered-p state) t)
    (when (h2-state-timer state)
      (ignore-errors (cl-pnet:timer-stop (h2-state-timer state))))
    (when (h2-state-on-response state)
      (funcall (h2-state-on-response state)
               (h2-state-response-status state)
               (h2-state-response-headers state)
               (coerce (h2-state-response-body state) '(simple-array (unsigned-byte 8) (*)))))))

(defun %fail (state condition)
  (unless (h2-state-delivered-p state)
    (setf (h2-state-delivered-p state) t)
    (when (h2-state-timer state)
      (ignore-errors (cl-pnet:timer-stop (h2-state-timer state))))
    (when (h2-state-on-error state)
      (funcall (h2-state-on-error state) condition))))

(defun %handle-frame (state frame)
  (let* ((header (frame-header frame))
         (type (frame-header-type header))
         (stream-id (frame-header-stream-id header)))
    (cond
      ((= type +frame-settings+)
       (unless (logtest +flag-ack+ (frame-header-flags header))
         (let ((ack (make-frame :header (make-frame-header :length 0 :type +frame-settings+
                                                          :flags +flag-ack+ :stream-id 0)
                                :payload (make-array 0 :element-type '(unsigned-byte 8)))))
           (cl-pnet:send-data (h2-state-connection state) (serialize-frame ack)))))
      ((= type +frame-headers+)
       (when (= stream-id (h2-state-stream-id state))
         (multiple-value-bind (frag es eh padded priority) (parse-headers-frame frame)
           (declare (ignore padded priority))
           (%buffer-append (h2-state-headers-buffer state) frag)
           (setf (h2-state-end-headers-p state) eh)
           (when eh
             (let ((decoded (hpack-decode (h2-state-decoder state)
                                          (coerce (h2-state-headers-buffer state) '(simple-array (unsigned-byte 8) (*))))))
               (setf (h2-state-response-headers state) decoded)
               (let ((status-pair (assoc ":status" decoded :test #'string=)))
                 (when status-pair
                   (setf (h2-state-response-status state)
                         (parse-integer (cdr status-pair)))))
               (setf (fill-pointer (h2-state-headers-buffer state)) 0)))
           (when es
             (setf (h2-state-end-stream-p state) t)
             (%deliver state)))))
      ((= type +frame-continuation+)
       (when (= stream-id (h2-state-stream-id state))
         (multiple-value-bind (frag eh) (parse-continuation-frame frame)
           (%buffer-append (h2-state-headers-buffer state) frag)
           (when eh
             (let ((decoded (hpack-decode (h2-state-decoder state)
                                          (coerce (h2-state-headers-buffer state) '(simple-array (unsigned-byte 8) (*))))))
               (setf (h2-state-response-headers state) decoded)
               (let ((status-pair (assoc ":status" decoded :test #'string=)))
                 (when status-pair
                   (setf (h2-state-response-status state)
                         (parse-integer (cdr status-pair)))))
               (setf (fill-pointer (h2-state-headers-buffer state)) 0))
             (setf (h2-state-end-headers-p state) t)))))
      ((= type +frame-data+)
       (when (= stream-id (h2-state-stream-id state))
         (multiple-value-bind (data es) (parse-data-frame frame)
           (%buffer-append (h2-state-response-body state) data)
           (when es
             (setf (h2-state-end-stream-p state) t)
             (%deliver state)))))
      ((= type +frame-rst-stream+)
       (when (= stream-id (h2-state-stream-id state))
         (%fail state (make-condition 'simple-error :format-control "Stream reset by peer"))))
      ((= type +frame-goaway+)
       (%fail state (make-condition 'simple-error :format-control "GOAWAY received")))
      ((= type +frame-ping+)
       (unless (logtest +flag-ack+ (frame-header-flags header))
         (let ((ack (make-ping-frame (frame-payload frame) :ack t)))
           (cl-pnet:send-data (h2-state-connection state) (serialize-frame ack)))))
      (t nil))))

(defun %process-buffer (state)
  (let ((buf (h2-state-response-buffer state)))
    (loop
      (let ((octets (coerce buf '(simple-array (unsigned-byte 8) (*)))))
        (multiple-value-bind (frame consumed)
            (parse-frame octets)
          (when (or (null frame) (zerop consumed)) (return))
          (%handle-frame state frame)
          (when (h2-state-delivered-p state) (return))
          (let ((remaining (- (length buf) consumed)))
            (when (plusp remaining)
              (replace buf buf :start1 0 :start2 consumed :end2 (length buf))
              (setf (fill-pointer buf) remaining))
            (when (zerop remaining)
              (setf (fill-pointer buf) 0))))))))

;;; ---- Public API ----

(defun http2-request (connection method uri &key headers body host on-response on-error timeout)
  "Send an HTTP/2 request over CONNECTION. Sends connection preface + SETTINGS
+ request in one go. Calls ON-RESPONSE with (status headers body) or ON-ERROR
with a condition. TIMEOUT in seconds."
  (let ((state (make-h2-state :connection connection
                              :stream-id 1
                              :on-response on-response
                              :on-error on-error)))
    (let ((authority (or host "localhost")))
      ;; Connection preface
      (cl-pnet:send-data connection +h2-connection-preface+)
      ;; Client SETTINGS
      (let ((settings-frame (make-settings-frame (settings-to-alist (make-settings)))))
        (cl-pnet:send-data connection (serialize-frame settings-frame)))
      ;; Request HEADERS
      (let* ((req-headers (append (list (cons ":method" (string-upcase (string method)))
                                        (cons ":path" uri)
                                        (cons ":scheme" "https")
                                        (cons ":authority" authority))
                                  headers))
             (header-frag (hpack-encode (h2-state-encoder state) req-headers))
             (headers-frame (make-headers-frame 1 header-frag :end-headers t :end-stream (null body))))
        (cl-pnet:send-data connection (serialize-frame headers-frame)))
      ;; Request DATA (if body)
      (when body
        (let ((data-frame (make-data-frame 1 body :end-stream t)))
          (cl-pnet:send-data connection (serialize-frame data-frame)))))
    ;; Register read callback
    ;; A connection's read callback takes the octets alone on every backend.
    (cl-pnet:tcp-read connection
                      (lambda (data)
                        (unless (h2-state-delivered-p state)
                          (%buffer-append (h2-state-response-buffer state) data)
                          (%process-buffer state))))
    ;; Timeout
    (when (and timeout (plusp timeout))
      (setf (h2-state-timer state)
            (cl-pnet:timer-start
             timeout 0
             (lambda ()
               (%fail state (make-condition 'simple-error
                                           :format-control "HTTP/2 request timed out"))))))
    state))

(defun http2-request-sync (connection method uri &key headers body host timeout)
  (let ((result nil) (err nil) (done nil))
    (http2-request connection method uri
                   :headers headers :body body :host host
                   :on-response (lambda (s h b) (setf result (list s h b) done t))
                   :on-error (lambda (e) (setf err e done t))
                   :timeout (or timeout 30))
    (loop until done do (cl-pnet:event-loop-run-once))
    (if err
        (error err)
        (values (first result) (second result) (third result)))))
