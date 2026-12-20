(asdf:defsystem #:cl-pnet-http1
  :description "HTTP/1.1 client over a transport connection."
  :author "pesekey"
  :license "GPL-3.0-or-later"
  :version "0.0.1.1"
  :depends-on (#:cl-pnet #:cl-http1-codec)
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "packages")
                             (:file "client")))))