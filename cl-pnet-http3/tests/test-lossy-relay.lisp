;;; End-to-end HTTP/3 handshake and upload/echo through a lossy UDP relay.
;;;
;;; Run (from the cl-pnet-http-libs checkout):
;;;   H3_LOSS_PERCENT=10 H3_LOSS_SEED=1 sbcl --non-interactive \
;;;     --load cl-pnet-http3/tests/test-lossy-relay.lisp
;;;
;;; Environment:
;;;   H3_LOSS_PERCENT  packet drop percentage in each direction (default 10)
;;;   H3_LOSS_SEED     relay random seed (default 1)
;;;   H3_LOSS_PORT     server UDP port (default 44370; relay uses port + 1)
;;;
;;; This starts its own event loop, so do not load it into a process that is
;;; already running one.

(load (merge-pathnames "../../tests/pnet-backend.lisp"
                       (make-pathname :name nil :type nil :defaults *load-truename*)))

(require :asdf)
(ql:quickload :cl-pnet-quic)
(ql:quickload :cl-pnet-http3)

(setf cl-pnet-quic:*quic-client-trust-store*
      (list (merge-pathnames "server-cert.pem" *pnet-test-certs-dir*))
      cl-pnet-quic:*quic-server-cert-path*
      (merge-pathnames "server-cert.pem" *pnet-test-certs-dir*)
      cl-pnet-quic:*quic-server-key-path*
      (merge-pathnames "server-key.pem" *pnet-test-certs-dir*))

(let ((pass 0) (fail 0))
  (flet ((check (name passed &optional detail)
           (if passed
               (progn (incf pass) (format t "  PASS ~A~%" name))
               (progn (incf fail)
                      (format t "  FAIL ~A  ~A~%" name detail)))
           (force-output))
         (env-int (name default)
           (or (ignore-errors (parse-integer (uiop:getenv name)))
               default)))
    (let* ((size (* 128 1024))
           (upload (make-array size :element-type '(unsigned-byte 8)))
           (rate (env-int "H3_LOSS_PERCENT" 10))
           (seed (env-int "H3_LOSS_SEED" 1))
           (port (env-int "H3_LOSS_PORT" 44370))
           (relay-port (1+ port))
           (relay-script (merge-pathnames "lossy-relay.py"
                                          (make-pathname :name nil :type nil
                                                         :defaults *load-truename*)))
           (server-size nil)
           (done nil)
           (error nil)
           (status nil)
           (body nil)
           (data-bytes 0)
           (headers-count 0)
           (chunks nil)
           (relay nil)
           (conn nil))
      (dotimes (i size)
        (setf (aref upload i) (mod i 251)))
      (setf cl-pnet-http3::*h3-server-handler*
            (lambda (method path headers body)
              (declare (ignore method headers))
              (if (string= path "/echo")
                  (let ((flat (cl-pnet-http3::h3-request-body-bytes body)))
                    (setf server-size (length flat))
                    (values 200 nil flat))
                  (values 200 nil "hello"))))
      (unwind-protect
           (progn
             (setf relay
                   (uiop:launch-program
                    (list "python3" (namestring relay-script)
                          (princ-to-string relay-port)
                          (princ-to-string port)
                          (format nil "~D" (/ rate 100.0))
                          (format nil "~D" (/ rate 100.0))
                          (princ-to-string seed))))
             (sleep 0.4)
             (cl-pnet-quic:quic-server-start :port port)
             (bt:make-thread (lambda () (cl-pnet:event-loop-run))
                             :name "event-loop")
             (sleep 0.4)
             (setf conn (cl-pnet-quic:quic-client-connect
                         "127.0.0.1" relay-port
                         :server-name "localhost"))
             (let ((deadline (+ (get-internal-real-time)
                                (* 40 internal-time-units-per-second))))
               (loop while (and (not (member (cl-pnet-quic::quic-connection-state conn)
                                             '(:1rtt :confirmed)))
                                (null (cl-pnet-quic::quic-connection-error conn))
                                (< (get-internal-real-time) deadline))
                     do (sleep 0.05)))
             (check 'handshake
                    (and (member (cl-pnet-quic::quic-connection-state conn)
                                 '(:1rtt :confirmed))
                         (null (cl-pnet-quic::quic-connection-error conn)))
                    (format nil "state=~A err=~S"
                            (cl-pnet-quic::quic-connection-state conn)
                            (cl-pnet-quic::quic-connection-error conn)))
             (when (member (cl-pnet-quic::quic-connection-state conn)
                           '(:1rtt :confirmed))
               (let ((sid (cl-pnet-http3:h3-client-request
                           conn "POST" "/echo"
                           :authority "localhost"
                           :headers (list (cons "host" "localhost"))
                           :body upload
                           :body-limit (* 2 size)
                           :on-headers (lambda (s headers)
                                         (declare (ignore headers))
                                         (incf headers-count)
                                         (setf status s))
                           :on-data (lambda (payload)
                                      (incf data-bytes (length payload))
                                      (push (length payload) chunks))
                           :on-error (lambda (e)
                                       (setf error e done t))
                           :callback (lambda (sid s headers b)
                                       (declare (ignore sid headers))
                                       (setf status s body b done t)))))
                 (check 'request-sent (not (null sid)))
                 (let ((deadline (+ (get-internal-real-time)
                                    (* 40 internal-time-units-per-second))))
                   (loop while (and (not done)
                                    (< (get-internal-real-time) deadline))
                         do (sleep 0.05)))
                 (check 'response-finished done "timed out")
                 (check 'no-error (null error) (format nil "~S" error))
                 (check 'status-200 (eql status 200) (format nil "~S" status))
                 (check 'server-got-upload (= server-size size)
                        (format nil "~S" server-size))
                 (check 'body-length (= (and body (length body)) size)
                        (format nil "~S" (and body (length body))))
                 (check 'body-matches-upload
                        (and body
                             (loop for i below size
                                   always (= (aref body i) (aref upload i)))))
                 (check 'on-data-total (= data-bytes size)
                        (format nil "~S" data-bytes))
                 (check 'on-headers-once (= headers-count 1)
                        (format nil "~S" headers-count))
                 (check 'data-frames-chunked
                        (and (plusp (length chunks))
                             (> (length chunks) 1)
                             (every (lambda (n) (<= n 65536)) chunks))
                        (format nil "~S" (reverse chunks))))))
        (ignore-errors (cl-pnet-quic:quic-server-stop))
        (when relay
          (ignore-errors (uiop:terminate-process relay))
          (sleep 0.1)))
      (format t "~%=== HTTP/3 lossy relay (~D%, seed ~D): ~D passed, ~D failed ===~%"
              rate seed pass fail)
      (force-output)
      (uiop:quit (if (zerop fail) 0 1)))))
