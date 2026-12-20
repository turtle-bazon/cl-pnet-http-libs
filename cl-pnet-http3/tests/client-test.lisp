(in-package #:cl-user)

(defpackage #:cl-pnet-http3-tests
  (:use #:cl #:fiveam #:cl-pnet-http3))

(in-package #:cl-pnet-http3-tests)

(def-suite h3-client-test-suite :description "HTTP/3 client tests")
(in-suite h3-client-test-suite)

(test http3-request-function-exists
  "http3-request function is defined and callable."
  (is (fboundp 'http3-request)))

(test http3-request-sync-function-exists
  "http3-request-sync function is defined and callable."
  (is (fboundp 'http3-request-sync)))
