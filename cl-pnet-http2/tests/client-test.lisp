(in-package #:cl-user)

(defpackage #:cl-pnet-http2-tests
  (:use #:cl #:fiveam #:cl-pnet-http2))

(in-package #:cl-pnet-http2-tests)

(def-suite h2-client-test-suite :description "HTTP/2 client tests")
(in-suite h2-client-test-suite)

(test http2-request-function-exists
  "http2-request function is defined and callable."
  (is (fboundp 'http2-request)))

(test http2-request-sync-function-exists
  "http2-request-sync function is defined and callable."
  (is (fboundp 'http2-request-sync)))

(test connection-preface-is-the-rfc-9113-octets
  "The client preface is the 24 octets of RFC 9113 section 3.4.

Written as a string literal \"PRI * HTTP/2.0\\r\\n\\r\\nSM\\r\\n\\r\\n\" it is the
letters r and n, not CR and LF: the preface never terminates, no server
answers, and the client times out. Compare the octets, not a string."
  (is (equalp cl-pnet-http2::+h2-connection-preface+
              (coerce #(80 82 73 32 42 32 72 84 84 80 47 50 46 48
                        13 10 13 10 83 77 13 10 13 10)
                      '(vector (unsigned-byte 8)))))
  (is (= 24 (length cl-pnet-http2::+h2-connection-preface+))))

(test stream-manager-basic
  "Stream manager create/get/close works."
  (let ((conn (cl-pnet-http2:make-http2-connection)))
    (is (not (null conn)))
    (let ((s (cl-pnet-http2:create-stream conn 1)))
      (is (not (null s)))
      (is (= 1 (cl-pnet-http2:http2-stream-id s)))
      (is (eq s (cl-pnet-http2:get-stream conn 1)))
      (cl-pnet-http2:close-stream conn 1)
      (is (null (cl-pnet-http2:get-stream conn 1))))))

(test stream-window-tracking
  "Window consumption works."
  (let ((conn (cl-pnet-http2:make-http2-connection)))
    (let ((s (cl-pnet-http2:create-stream conn 3)))
      (is (cl-pnet-http2:consume-local-window conn s 100))
      (is (= 65435 (cl-pnet-http2:http2-stream-local-window-size s)))
      (is (not (cl-pnet-http2:consume-local-window conn s 100000))))))

(test stream-body-accumulation
  "Body append and end-stream tracking."
  (let ((conn (cl-pnet-http2:make-http2-connection)))
    (let ((s (cl-pnet-http2:create-stream conn 5)))
      (cl-pnet-http2:append-stream-body s (coerce '(1 2 3) '(simple-array (unsigned-byte 8) (*))))
      (is (= 3 (length (cl-pnet-http2:http2-stream-data-buffer s))))
      (cl-pnet-http2:stream-receive-end-stream s)
      (is (cl-pnet-http2:http2-stream-end-stream-received s)))))

(test stream-limit
  "Stream limit is enforced."
  (let ((conn (cl-pnet-http2:make-http2-connection :max-concurrent-streams 2)))
    (is (not (null (cl-pnet-http2:create-stream conn 1))))
    (is (not (null (cl-pnet-http2:create-stream conn 3))))
    ;; Third peer stream should be rejected
    (is (null (cl-pnet-http2:create-stream conn 5)))))
