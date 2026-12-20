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

## Loading

Point ASDF at this repository tree, then load systems by name:

```lisp
(asdf:initialize-source-registry
 (list :source-registry
       (list :tree "/path/to/cl-pnet-http-libs/")
       :inherit-configuration))
(asdf:load-system "cl-pnet-http3")
```

The HTTP codecs are in `cl-http-codecs`, and the event loop, TLS and QUIC
transport are in `cl-pnet-base-libs`.

## Tests

Test certificates are generated on demand into `build/test-certs/`, never
committed.  The tests use FiveAM and the `cl-pnet` test backend selected by
`PNET_BACKEND` (`puma` by default, or `libev`, `libuv`).

```sh
make test-certs
make test-http1
make test-http2
make test-http3
make test-h3-parser
make test-h3-datagram
make test-h3-capsule
make test-h3-integration
make test-cancel
make test
```

Optional targets for external peers are run on request only:

```sh
make test-external-compliance
make test-compliance-harness
make interop-aioquic
make interop-chromium
```

## License

GPL-3.0-or-later.  See `LICENSE`.
