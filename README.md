# cl-pnet-http-libs

HTTP client and protocol systems built on the `cl-pnet` event loop and the
`cl-http-codecs` wire codecs.  Each system keeps its own ASDF and package names.

| System           | Depends on                                  | What it does |
| ---------------- | ------------------------------------------- | ------------ |
| `cl-pnet-http1`  | `cl-pnet`, `cl-http1-codec`                 | HTTP/1.1 requests over a transport connection |
| `cl-pnet-http2`  | `cl-pnet`, `cl-http2-codec`                 | HTTP/2 client and connection stream management |
| `cl-pnet-http3`  | `cl-pnet`, `cl-pnet-quic`, `bordeaux-threads`, `flexi-streams` | HTTP/3 over QUIC, including QPACK, datagrams, capsules and the client/server protocol layer |

TLS lives in `cl-ssl` and is used through `cl-pnet-tls`; this repository does
not implement a TLS stack of its own.

## Examples

The client entry points call their response callback with
`(STATUS HEADERS BODY)`, where `BODY` is an octet vector, and call the error
callback with a condition.  Every request takes a `:TIMEOUT` in seconds and
the synchronous variants return `(VALUES STATUS HEADERS BODY)`.

### HTTP/1.1

Open a `cl-pnet` connection and send the request once it is connected:

```lisp
(defun fetch-http1 (host path &key (port 80))
  (let ((conn
          (cl-pnet:make-tcp-connection
           host port
           :on-connect
           (lambda (c)
             (cl-pnet-http1:http-request
              c
              (list :method "GET"
                    :uri path
                    :headers (list (cons "Host" host)
                                   (cons "Connection" "close")))
              :timeout 10
              :on-response
              (lambda (status headers body)
                (format t "HTTP ~D~%~{  ~A~%~}" status headers)
                (format t "~D body bytes~%" (length body))
                (cl-pnet:close-connection c)
                (cl-pnet:event-loop-stop))
              :on-error
              (lambda (err)
                (format *error-output* "request failed: ~A~%" err)
                (cl-pnet:close-connection c)
                (cl-pnet:event-loop-stop))))
           :on-error
           (lambda (err)
             (format *error-output* "connect failed: ~A~%" err)
             (cl-pnet:event-loop-stop)))))
    (when conn
      (cl-pnet:event-loop-run))))
```

### HTTP/2

`cl-pnet-http2` sends the connection preface, SETTINGS and the request over a
transport connection.  This example uses a direct cleartext HTTP/2
connection:

```lisp
(defun fetch-http2 (host port path &key (authority host))
  (let ((conn
          (cl-pnet:make-tcp-connection
           host port
           :on-connect
           (lambda (c)
             (cl-pnet-http2:http2-request
              c "GET" path
              :host authority
              :headers '(("user-agent" . "cl-pnet-http2"))
              :timeout 10
              :on-response
              (lambda (status headers body)
                (format t "HTTP/2 ~D~%~{  ~A~%~}" status headers)
                (format t "~D body bytes~%" (length body))
                (cl-pnet:close-connection c)
                (cl-pnet:event-loop-stop))
              :on-error
              (lambda (err)
                (format *error-output* "request failed: ~A~%" err)
                (cl-pnet:close-connection c)
                (cl-pnet:event-loop-stop))))
           :on-error
           (lambda (err)
             (format *error-output* "connect failed: ~A~%" err)
             (cl-pnet:event-loop-stop)))))
    (when conn
      (cl-pnet:event-loop-run))))
```

### HTTP/3

HTTP/3 runs over a QUIC connection from `cl-pnet-quic`.  The ALPN defaults to
`("h3")`; supply `:TRUST-STORE` to verify the server certificate:

```lisp
(defun fetch-http3 (host port path &key trust-store)
  (let ((conn (cl-pnet-quic:quic-client-connect
               host port
               :server-name host
               :alpn '("h3")
               :trust-store trust-store)))
    (unwind-protect
         (multiple-value-bind (status headers body)
             (cl-pnet-http3:http3-request-sync
              conn "GET" path
              :headers '(("user-agent" . "cl-pnet-http3"))
              :timeout 10)
           (format t "HTTP/3 ~D~%~{  ~A~%~}" status headers)
           (format t "~D body bytes~%" (length body))
           body)
      (cl-pnet-quic:quic-client-close conn))))
```

For push, priority, datagrams and capsules, `h3-client-request` exposes the
stream-level API.  A server registers its application handler on the UDP
socket returned by `quic-server-start`:

```lisp
(defun start-http3-server (cert-path key-path &key (port 4443))
  (let ((socket (cl-pnet-quic:quic-server-start
                 :port port
                 :cert-path cert-path
                 :key-path key-path
                 :protocols '("h3"))))
    (cl-pnet-http3:h3-register-server-handler
     socket
     (lambda (method path headers body)
       (declare (ignore headers))
       (format t "~A ~A (~D body bytes)~%" method path (length body))
       (values 200
               '(("content-type" . "text/plain; charset=utf-8"))
               (format nil "Hello from HTTP/3 at ~A" path))))
    (cl-pnet:event-loop-run)))
```

## License

GPL-3.0-or-later.  See `LICENSE`.
