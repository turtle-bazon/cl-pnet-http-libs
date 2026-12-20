(asdf:defsystem #:cl-pnet-http1-tests
  :description "Tests for cl-pnet-http1"
  :author "pesekey"
  :license "GPL-3.0-or-later"
  :depends-on (#:cl-pnet-http1 #:cl-pnet #:fiveam)
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "client-test"))))
  :perform (test-op (op c)
             (uiop:symbol-call :fiveam :run! (uiop:find-symbol* :client-test-suite :cl-pnet-http1-tests))))