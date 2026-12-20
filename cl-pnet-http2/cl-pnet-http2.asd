(asdf:defsystem #:cl-pnet-http2
  :description "HTTP/2 client over a transport connection."
  :author "pesekey"
  :license "GPL-3.0-or-later"
  :version "0.0.1.3"
  :depends-on (#:cl-pnet #:cl-http2-codec)
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "packages")
                             (:file "streams")
                             (:file "client")))))