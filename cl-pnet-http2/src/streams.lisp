(in-package #:cl-pnet-http2)

;;; ---- HTTP/2 stream management (shared by client and server) ----
;;; Uses cl-http2-codec for frame types and HPACK, manages state here.

;;; Stream states (re-export from codec)
(defconstant +stream-idle+ cl-http2-codec:+stream-idle+)
(defconstant +stream-open+ cl-http2-codec:+stream-open+)
(defconstant +stream-half-closed-remote+ cl-http2-codec:+stream-half-closed-remote+)
(defconstant +stream-half-closed-local+ cl-http2-codec:+stream-half-closed-local+)
(defconstant +stream-closed+ cl-http2-codec:+stream-closed+)

(defstruct http2-stream
  (id 0 :type (integer 0 *))
  (state +stream-idle+ :type (integer 0 6))
  (priority 16 :type integer)
  (depends-on 0 :type integer)
  (exclusive nil :type boolean)
  (headers nil :type list)
  (data-buffer (make-array 0 :element-type '(unsigned-byte 8)
                          :adjustable t :fill-pointer 0)
   :type (array (unsigned-byte 8)))
  (local-window-size 65535 :type integer)
  (remote-window-size 65535 :type integer)
  (end-stream-received nil :type boolean)
  (header-block nil)
  (responded nil :type boolean)
  (pending-data nil)
  ;; Trailers that must follow PENDING-DATA.  When a response has both a
  ;; body larger than the send window and trailers, the last DATA frame
  ;; cannot carry END_STREAM; the trailers HEADERS do.
  (pending-trailers nil)
  (send-window 65535 :type integer)
  (recv-window 65535 :type integer)
  ;; WebSocket-over-HTTP/2 (RFC 8441) state, when this stream is an
  ;; extended CONNECT upgraded to WebSocket. NIL for ordinary requests.
  (ws-state nil)
  ;; Opaque server state for a response body that is still being produced
  ;; (a streamed file or an application's writer). It lives and dies with the
  ;; stream, so a reset stream takes its body source with it.
  (streaming-response nil))

(defstruct (http2-connection (:constructor %make-http2-connection))
  (streams (make-hash-table) :type hash-table)
  (next-stream-id 1 :type (integer 0 *))
  (next-pushed-stream-id 2 :type integer)
  (max-concurrent-streams 100 :type integer)
  (local-settings nil :type list)
  (remote-settings nil :type list)
  (local-window-size 65535 :type integer)
  (remote-window-size 65535 :type integer)
  ;; The peer's SETTINGS_INITIAL_WINDOW_SIZE: the window every new stream
  ;; starts with. Distinct from REMOTE-WINDOW-SIZE, which is the connection's
  ;; own send window and shrinks as DATA goes out. Seeding a stream from that
  ;; one gave every stream after the first a window reduced by everything
  ;; already sent on the connection.
  (peer-initial-window-size 65535 :type integer)
  (max-frame-size 16384 :type integer)
  (hpack-encoder nil)
  (hpack-decoder nil))

(defun make-http2-connection (&key (max-concurrent-streams 100)
                                    (initial-window-size 65535)
                                    (peer-initial-window-size 65535)
                                    (max-frame-size 16384)
                                    (hpack-encoder (cl-http2-codec:make-hpack-encoder))
                                    (hpack-decoder (cl-http2-codec:make-hpack-decoder)))
  (%make-http2-connection
   :streams (make-hash-table)
   :max-concurrent-streams max-concurrent-streams
   :local-settings (list (cons cl-http2-codec:+settings-header-table-size+ 4096)
                         (cons cl-http2-codec:+settings-max-concurrent-streams+ max-concurrent-streams)
                         (cons cl-http2-codec:+settings-initial-window-size+ initial-window-size)
                         (cons cl-http2-codec:+settings-max-frame-size+ max-frame-size)
                         (cons cl-http2-codec:+settings-max-header-list-size+ #xFFFFFFFF))
   :local-window-size initial-window-size
   :remote-window-size initial-window-size
   :peer-initial-window-size peer-initial-window-size
   :max-frame-size max-frame-size
   :hpack-encoder hpack-encoder
   :hpack-decoder hpack-decoder))

(defun get-stream (connection stream-id)
  "Get stream by ID, or NIL."
  (gethash stream-id (http2-connection-streams connection)))

(defun create-stream (connection stream-id &optional (priority 16) (depends-on 0) (exclusive nil))
  "Create a new stream. Returns the stream, or NIL if stream limit reached."
  (let ((open-count 0))
    (maphash (lambda (key entry)
               (declare (ignore entry))
               (when (oddp key) (incf open-count)))
             (http2-connection-streams connection))
    (when (>= open-count (http2-connection-max-concurrent-streams connection))
      (return-from create-stream nil)))
  (let ((stream (make-http2-stream
                 :id stream-id
                 :state +stream-open+
                 :priority priority
                 :depends-on depends-on
                 :exclusive exclusive
                 ;; RFC 9113 6.9.2: a new stream starts with the peer's
                 ;; SETTINGS_INITIAL_WINDOW_SIZE, not with whatever is left of
                 ;; the connection's send window. Seeding it from the latter
                 ;; made each stream after the first start smaller than the one
                 ;; before, and once the connection window was exhausted the
                 ;; next streams began at zero and never resumed - their
                 ;; WINDOW_UPDATEs only ever credited the connection.
                 :remote-window-size
                 (http2-connection-peer-initial-window-size connection))))
    (setf (gethash stream-id (http2-connection-streams connection)) stream)
    stream))

(defun close-stream (connection stream-id)
  "Close a stream."
  (let ((stream (get-stream connection stream-id)))
    (when stream
      (setf (http2-stream-state stream) +stream-closed+)
      (remhash stream-id (http2-connection-streams connection)))
    (values)))

(defun close-stream-if-finished (connection stream-id)
  "Close STREAM-ID if both directions are done."
  (let ((stream (get-stream connection stream-id)))
    (when (and stream
               (http2-stream-end-stream-received stream)
               (null (http2-stream-pending-data stream)))
      (close-stream connection stream-id))))

(defun consume-local-window (connection stream payload-length)
  "Consume SEND window for STREAM. Returns T if allowed."
  (let ((stream (if (integerp stream) (get-stream connection stream) stream)))
    (when stream
      (when (>= (http2-stream-local-window-size stream) payload-length)
        (decf (http2-stream-local-window-size stream) payload-length)
        (decf (http2-connection-local-window-size connection) payload-length)
        t))))

(defun append-stream-body (stream data &optional (max-bytes nil))
  "Append DATA to STREAM's body buffer. Returns NIL if MAX-BYTES would be exceeded.

The buffer grows geometrically and each DATA frame is copied with REPLACE.
Pushing byte by byte made a 64 MB upload tens of millions of generic
sequence calls, all on the event loop."
  (when stream
    (let* ((buf (http2-stream-data-buffer stream))
           (old (length buf))
           (n (length data))
           (total (+ old n))
           (capacity (array-total-size buf)))
      (when (and max-bytes (> total max-bytes))
        (return-from append-stream-body nil))
      (when (> total capacity)
        (adjust-array buf (max total
                               (if (zerop capacity)
                                   65536
                                   (* capacity 2)))))
      (setf (fill-pointer buf) total)
      (replace buf data :start1 old)
      t)))

(defun stream-receive-end-stream (stream)
  "Mark that END_STREAM was received on STREAM."
  (when stream
    (setf (http2-stream-end-stream-received stream) t)))

;; http2-stream-end-stream-received is the defstruct accessor; use it directly.

;; http2-stream-header-block is the defstruct accessor.

(defun append-header-block (stream data)
  "Append DATA to STREAM's header block."
  (when stream
    (setf (http2-stream-header-block stream)
          (nconc (http2-stream-header-block stream) (list data)))))

(defun flatten-header-block (stream)
  "Flatten STREAM's header block into a single octet vector, or NIL."
  (when stream
    (let ((block (http2-stream-header-block stream)))
      (when block
        (let* ((total (reduce #'+ block :key #'length))
               (result (make-array total :element-type '(unsigned-byte 8)))
               (pos 0))
          (dolist (chunk block)
            (replace result chunk :start1 pos)
            (incf pos (length chunk)))
          result)))))

(defun clear-header-block (stream)
  "Clear STREAM's header block after decoding."
  (when stream
    (setf (http2-stream-header-block stream) nil)))



(defun consume-remote-window (connection stream payload-length)
  "Consume RECEIVE window for STREAM. Returns T if allowed."
  (let ((stream (if (integerp stream) (get-stream connection stream) stream)))
    (when stream
      (when (>= (http2-stream-remote-window-size stream) payload-length)
        (decf (http2-stream-remote-window-size stream) payload-length)
        (decf (http2-connection-remote-window-size connection) payload-length)
        t))))

(defun add-remote-window (connection stream increment)
  "Add to the remote (peer's) send window for STREAM, from a WINDOW_UPDATE.
RFC 9113 6.9.1: a stream WINDOW_UPDATE credits that stream only; the
connection window moves only for a stream-0 update, which the caller handles
directly. Crediting both here let one stream's update inflate the connection
window and eventually overrun the peer's flow control."
  (let ((stream (if (integerp stream) (get-stream connection stream) stream)))
    (when stream
      (incf (http2-stream-remote-window-size stream) increment))))

(defun add-local-window (connection stream increment)
  "Add to the local (our) window for STREAM (WINDOW_UPDATE sent by peer)."
  (let ((stream (if (integerp stream) (get-stream connection stream) stream)))
    (when stream
      (incf (http2-stream-local-window-size stream) increment)
      (incf (http2-connection-local-window-size connection) increment))))

(defun http2-stream-open-p (stream)
  "T if STREAM is in OPEN state."
  (and stream (= (http2-stream-state stream) +stream-open+)))

(defun http2-stream-closed-p (stream)
  "T if STREAM is in CLOSED state."
  (and stream (= (http2-stream-state stream) +stream-closed+)))

(defun peer-initiated-stream-p (stream-id)
  "T when STREAM-ID is a stream the peer opened (odd ids)."
  (oddp stream-id))

(defun stream-limit-reached-p (connection stream-id)
  "T when the peer has opened as many concurrent streams as we advertised."
  (and (peer-initiated-stream-p stream-id)
       (let ((open 0))
         (maphash (lambda (key entry)
                    (declare (ignore entry))
                    (when (peer-initiated-stream-p key) (incf open)))
                  (http2-connection-streams connection))
         (>= open (http2-connection-max-concurrent-streams connection)))))


(defun make-http2-connection-with-settings (settings-alist)
  "Create connection with specific local settings."
  ;; SETTINGS-ALIST is not applied yet: the constructor builds a connection
  ;; with its built-in defaults, and no caller currently passes overrides.
  (declare (ignore settings-alist))
  (make-http2-connection))
(eval-when (:load-toplevel :execute)
  (dolist (sym '(http2-stream http2-stream-id http2-stream-state
                http2-stream-priority http2-stream-depends-on
                http2-stream-exclusive http2-stream-headers
                http2-stream-data-buffer http2-stream-local-window-size
                http2-stream-remote-window-size http2-stream-end-stream-received
                http2-stream-header-block http2-stream-responded
                http2-stream-pending-data http2-stream-send-window
                http2-stream-recv-window http2-stream-ws-state
                http2-stream-streaming-response
                http2-connection http2-connection-streams
                http2-connection-next-stream-id
                http2-connection-max-concurrent-streams
                http2-connection-local-settings
                http2-connection-remote-settings
                http2-connection-local-window-size
                http2-connection-remote-window-size
                http2-connection-peer-initial-window-size
                http2-connection-max-frame-size
                http2-connection-hpack-encoder
                http2-connection-hpack-decoder
                make-http2-connection get-stream create-stream
                close-stream close-stream-if-finished
                consume-local-window append-stream-body
                stream-receive-end-stream
                append-header-block flatten-header-block clear-header-block
                http2-connection-local-settings
                http2-connection-remote-window-size
                consume-remote-window add-remote-window add-local-window
                http2-stream-open-p http2-stream-closed-p
                http2-stream-half-closed-remote-p http2-stream-half-closed-local-p
                peer-initiated-stream-p stream-limit-reached-p
                http2-connection-max-concurrent-streams))
    (export sym :cl-pnet-http2)))


;;; ---- Compat aliases for pesekey server migration ----
(defun http2-connection-hpack-encode-context (conn)
  (http2-connection-hpack-encoder conn))
(defun http2-connection-hpack-decode-context (conn)
  (http2-connection-hpack-decoder conn))

(defun update-remote-window-size (connection stream-id increment)
  "Alias for add-remote-window (balkort compat)."
  (add-remote-window connection stream-id increment))

(defun next-pushed-stream-id (connection)
  "Allocate and return the next even stream id for server push."
  (let ((id (http2-connection-next-pushed-stream-id connection)))
    (incf (http2-connection-next-pushed-stream-id connection) 2)
    id))

(defun create-pushed-stream (connection promised-stream-id &optional (priority 16))
  "Register a PUSHed stream (even id) on CONNECTION."
  (when (stream-limit-reached-p connection promised-stream-id)
    (return-from create-pushed-stream nil))
  (let ((stream (make-http2-stream :id promised-stream-id
                                   :state +stream-half-closed-local+
                                   :priority priority
                                   :remote-window-size
                                   (http2-connection-peer-initial-window-size connection))))
    (setf (gethash promised-stream-id (http2-connection-streams connection)) stream)
    stream))

(defun stream-body-bytes (stream)
  "The body buffered for STREAM, as a plain byte vector."
  (let ((buf (http2-stream-data-buffer stream)))
    (let ((out (make-array (length buf) :element-type '(unsigned-byte 8))))
      (replace out buf)
      out)))

(defun encode-rst-stream-frame (stream-id error-code &optional debug-data)
  "Balkort-compat: build RST_STREAM frame bytes."
  (declare (ignore debug-data))
  (cl-http2-codec:serialize-frame
   (cl-http2-codec:make-rst-stream-frame stream-id error-code)))

(eval-when (:load-toplevel :execute)
  (export '(http2-stream-end-stream-received http2-stream-header-block
            http2-connection-hpack-encode-context http2-connection-hpack-decode-context
            update-remote-window-size next-pushed-stream-id create-pushed-stream
            stream-body-bytes encode-rst-stream-frame http2-connection-next-pushed-stream-id) :cl-pnet-http2))

(defvar *http2-server-push-enabled* nil
  "When true, the server may send PUSH_PROMISE frames.")
(eval-when (:load-toplevel :execute)
  (export '*http2-server-push-enabled* :cl-pnet-http2))
