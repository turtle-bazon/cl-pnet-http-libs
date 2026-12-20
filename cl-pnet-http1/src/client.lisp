(in-package #:cl-pnet-http1)

;;; ---- State ----

(defstruct http1-request-state
  connection
  request-octets
  response-buffer
  on-response
  on-error
  timer
  delivered-p
  (status nil)
  (headers nil)
  (body nil))

;;; ---- Helpers ----

(defun %make-buffer ()
  (make-array 4096 :element-type '(unsigned-byte 8) :fill-pointer 0 :adjustable t))

(defun %buffer-append (buf data)
  (loop for b across data do (vector-push-extend b buf)))

(defun %deliver (state status headers body)
  (unless (http1-request-state-delivered-p state)
    (setf (http1-request-state-delivered-p state) t)
    (when (http1-request-state-timer state)
      (ignore-errors (cl-pnet:timer-stop (http1-request-state-timer state))))
    (when (http1-request-state-on-response state)
      (funcall (http1-request-state-on-response state) status headers body))))

(defun %fail (state condition)
  (unless (http1-request-state-delivered-p state)
    (setf (http1-request-state-delivered-p state) t)
    (when (http1-request-state-timer state)
      (ignore-errors (cl-pnet:timer-stop (http1-request-state-timer state))))
    (when (http1-request-state-on-error state)
      (funcall (http1-request-state-on-error state) condition))))

(defun %try-parse-response (state)
  "Try to parse a complete response from the buffer. Returns T if delivered."
  (let* ((buf (http1-request-state-response-buffer state))
         (octets (coerce buf '(simple-array (unsigned-byte 8) (*)))))
    (multiple-value-bind (resp consumed)
        (cl-http1-codec:parse-http-response octets)
      (when resp
        ;; Remove consumed bytes from buffer (shift remaining)
        (let ((remaining (- (length buf) consumed)))
          (when (plusp remaining)
            (replace buf buf :start1 0 :start2 consumed :end2 (length buf))
            (setf (fill-pointer buf) remaining))
          (when (zerop remaining)
            (setf (fill-pointer buf) 0)))
        (%deliver state
                  (cl-http1-codec:http-response-status resp)
                  (cl-http1-codec:http-message-headers resp)
                  (cl-http1-codec:http-message-body resp))
        t))))

;;; ---- Public API ----

(defun http-request (connection request &key on-response on-error timeout)
  "Send REQUEST (an http-request struct or a plist) over CONNECTION.
Calls ON-RESPONSE with (status headers body) on success, ON-ERROR with a
condition on failure. TIMEOUT in seconds (default 30)."
  (let* ((req (if (typep request 'cl-http1-codec:http-request)
                  request
                  (cl-http1-codec:%make-http-request
                   :method (or (getf request :method) "GET")
                   :uri (or (getf request :uri) "/")
                   :version-major (or (getf request :version-major) 1)
                   :version-minor (or (getf request :version-minor) 1)
                   :headers (getf request :headers)
                   :body (getf request :body))))
         (octets (cl-http1-codec:serialize-http-request req))
         (state (make-http1-request-state
                 :connection connection
                 :request-octets octets
                 :response-buffer (%make-buffer)
                 :on-response on-response
                 :on-error on-error)))
    ;; Send request
    (cl-pnet:tcp-write connection octets
                       :on-error (lambda (err) (%fail state err)))
    ;; Register read callback
    ;; A connection's read callback takes the octets alone on every backend.
    (cl-pnet:tcp-read connection
                      (lambda (data)
                        (unless (http1-request-state-delivered-p state)
                          (%buffer-append (http1-request-state-response-buffer state) data)
                          (%try-parse-response state))))
    ;; Timeout
    (when (and timeout (plusp timeout))
      (setf (http1-request-state-timer state)
            (cl-pnet:timer-start
             timeout 0
             (lambda ()
               (%fail state (make-condition 'simple-error
                                           :format-control "HTTP request timed out"))))))
    state))

(defun http-request-sync (connection request &key timeout)
  "Synchronous wrapper around HTTP-REQUEST. Blocks until response or error.
Returns (values status headers body) or signals an error."
  (let ((result nil) (error nil) (done nil))
    (http-request connection request
                  :on-response (lambda (s h b) (setf result (list s h b) done t))
                  :on-error (lambda (e) (setf error e done t))
                  :timeout (or timeout 30))
    ;; Drive the event loop until the response arrives or times out.
    (loop until done do (cl-pnet:event-loop-run-once))
    (if error
        (error error)
        (values (first result) (second result) (third result)))))