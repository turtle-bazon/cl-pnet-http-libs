(in-package #:cl-user)

(defpackage #:cl-pnet-http1-tests
  (:use #:cl #:fiveam #:cl-pnet-http1 #:cl-http1-codec))

(in-package #:cl-pnet-http1-tests)

(def-suite client-test-suite :description "HTTP/1.1 client tests")
(in-suite client-test-suite)

(test http-request-function-exists
  "http-request function is defined and callable."
  (is (fboundp 'http-request)))

(test http-request-sync-function-exists
  "http-request-sync function is defined and callable."
  (is (fboundp 'http-request-sync)))

(test client-uses-codec
  "Client module depends on cl-http1-codec."
  (is (not (null (find-package :cl-http1-codec)))))

(test request-struct-accessible
  "HTTP request struct from codec is accessible."
  (let ((req (cl-http1-codec:%make-http-request :method "GET" :uri "/" :version-major 1 :version-minor 1)))
    (is (string= "GET" (cl-http1-codec:http-request-method req)))
    (is (string= "/" (cl-http1-codec:http-request-uri req)))))