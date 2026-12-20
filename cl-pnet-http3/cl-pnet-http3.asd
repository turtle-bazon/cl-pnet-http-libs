(asdf:defsystem #:cl-pnet-http3
  :description "HTTP/3 over QUIC (client and server protocol layer)."
  :author "pesekey"
  :license "GPL-3.0-or-later"
  :version "0.0.1.1"
  :depends-on (#:cl-pnet #:bordeaux-threads #:flexi-streams #:cl-pnet-quic)
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "packages")
                             (:file "qpack")
                             (:file "h3")
                             (:file "h3-datagram")
                             (:file "capsule")
                             (:file "client")))))
