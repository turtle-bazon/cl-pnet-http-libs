(asdf:defsystem #:cl-pnet-http2-tests
  :description "Tests for cl-pnet-http2"
  :author "pesekey"
  :license "GPL-3.0-or-later"
  :depends-on (#:cl-pnet-http2 #:cl-pnet #:fiveam)
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "client-test"))))
  :perform (test-op (op c)
             (uiop:symbol-call :fiveam :run! (uiop:find-symbol* :h2-client-test-suite :cl-pnet-http2-tests))))
