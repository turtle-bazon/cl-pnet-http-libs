(in-package #:cl-pnet-http3)

;;; ---- State ----

(defstruct h3-state
  connection
  (delivered-p nil)
  (on-response nil)
  (on-error nil)
  (timer nil))

;;; ---- Helpers ----

(defun %deliver (state status headers body)
  (unless (h3-state-delivered-p state)
    (setf (h3-state-delivered-p state) t)
    (when (h3-state-timer state)
      (ignore-errors (cl-pnet:timer-stop (h3-state-timer state))))
    (when (h3-state-on-response state)
      (funcall (h3-state-on-response state) status headers body))))

(defun %fail (state condition)
  (unless (h3-state-delivered-p state)
    (setf (h3-state-delivered-p state) t)
    (when (h3-state-timer state)
      (ignore-errors (cl-pnet:timer-stop (h3-state-timer state))))
    (when (h3-state-on-error state)
      (funcall (h3-state-on-error state) condition))))

;;; ---- Public API ----

(defun http3-request (connection method uri &key headers body host on-response on-error timeout)
  "Send an HTTP/3 request over a QUIC connection. Calls ON-RESPONSE with
(status headers body) or ON-ERROR with a condition. TIMEOUT in seconds."
  (let ((state (make-h3-state :connection connection
                              :on-response on-response
                              :on-error on-error)))
    (let ((stream-id (h3-client-request
                      connection method uri
                      :headers (or headers '())
                      :body body
                      :authority (when (and host (plusp (length host))) host)
                      :callback (lambda (sid status hdrs body)
                                  (declare (ignore sid))
                                  (%deliver state status hdrs body)))))
      (unless stream-id
        (%fail state (make-condition 'simple-error :format-control "No stream available"))))
    ;; Timeout
    (when (and timeout (plusp timeout))
      (setf (h3-state-timer state)
            (cl-pnet:timer-start
             timeout 0
             (lambda ()
               (%fail state (make-condition 'simple-error
                                           :format-control "HTTP/3 request timed out"))))))
    state))

(defun http3-request-sync (connection method uri &key headers body host timeout)
  (let ((result nil) (err nil) (done nil))
    (http3-request connection method uri
                   :headers headers :body body :host host
                   :on-response (lambda (s h b) (setf result (list s h b) done t))
                   :on-error (lambda (e) (setf err e done t))
                   :timeout (or timeout 30))
    (loop until done do (cl-pnet:event-loop-run-once))
    (if err
        (error err)
        (values (first result) (second result) (third result)))))