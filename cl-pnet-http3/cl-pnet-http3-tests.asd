(asdf:defsystem #:cl-pnet-http3-tests
  :description "Tests for cl-pnet-http3"
  :author "pesekey"
  :license "GPL-3.0-or-later"
  :depends-on (#:cl-pnet-http3 #:cl-pnet #:fiveam #:metabang-bind)
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "client-test"))))
  :perform (test-op (op c)
             (uiop:symbol-call :fiveam :run! (uiop:find-symbol* :h3-client-test-suite :cl-pnet-http3-tests))))
