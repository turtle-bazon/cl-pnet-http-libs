(defpackage #:cl-pnet-http1
  (:use #:cl)
  (:import-from #:cl-http1-codec
                #:http-request #:http-response
                #:parse-http-request #:parse-http-response
                #:serialize-http-request #:serialize-http-response
                #:message-complete-p)
  (:export
   #:http-request
   #:http-request-sync))