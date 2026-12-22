LISP            ?= sbcl
QUICKLISP_SETUP ?= $(HOME)/quicklisp/setup.lisp
# Disable Quicklisp's local-projects searcher: tests resolve systems from the
# checkout and dists, and ECL on Windows returns NIL for file-write-date on a
# directory, which breaks the local-projects index freshness check.
QL_INIT = --load "$(QUICKLISP_SETUP)" --eval '(setf ql:*local-project-directories* nil)'
# Use the shell so a Lisp path containing spaces is not split by notdir.
LISP_NAME       := $(shell basename "$(LISP)")

ifneq (,$(filter sbcl sbcl.exe,$(LISP_NAME)))
LISP_BATCH_FLAGS ?= --non-interactive
LISP_HEAP_FLAGS  ?= --dynamic-space-size 4096
else ifneq (,$(filter ecl ecl.exe,$(LISP_NAME)))
LISP_BATCH_FLAGS ?= --norc
LISP_HEAP_FLAGS  ?=
else ifneq (,$(filter ccl lx86cl lx86cl64 lx86cl64.exe lx86cl.exe wx86cl wx86cl64 wx86cl64.exe wx86cl.exe darm64cl,$(LISP_NAME)))
ifneq (,$(filter lx86cl lx86cl64 lx86cl64.exe lx86cl.exe wx86cl wx86cl64 wx86cl64.exe wx86cl.exe darm64cl,$(LISP_NAME)))
CCL_DEFAULT_DIRECTORY ?= $(dir $(abspath $(LISP)))
export CCL_DEFAULT_DIRECTORY
endif
LISP_BATCH_FLAGS ?= -n --batch
LISP_HEAP_FLAGS  ?=
else
LISP_BATCH_FLAGS ?= --non-interactive
LISP_HEAP_FLAGS  ?=
endif

LISP_FLAGS ?= $(LISP_HEAP_FLAGS)

PNET_BACKEND ?= puma
SSL_BACKEND ?= lisp
export PNET_BACKEND SSL_BACKEND

BUILD_DIR ?= $(CURDIR)/build
FASL_CACHE ?= $(BUILD_DIR)/fasl/$(PNET_BACKEND)-$(SSL_BACKEND)
ASDF_OUTPUT_TRANSLATIONS := (:output-translations (t ("$(FASL_CACHE)/" :implementation :**/ :*.*.*)) :ignore-inherited-configuration)
export ASDF_OUTPUT_TRANSLATIONS

CL_PNET_ROOT ?= $(CURDIR)
CL_PNET_TEST_CERTS ?= $(BUILD_DIR)/test-certs
export CL_PNET_ROOT CL_PNET_TEST_CERTS

RUN = "$(LISP)" $(LISP_FLAGS) $(LISP_BATCH_FLAGS) \
      $(QL_INIT) \
      --load tests/pnet-backend.lisp

.DEFAULT_GOAL := test

.PHONY: test test-certs test-http1 test-http2 test-http3 test-capsule \
        test-h3-parser test-h3-datagram test-h3-capsule test-h3-integration \
        test-cancel test-external-compliance test-compliance-harness \
        interop-aioquic interop-chromium clean-cache clean

test: test-http1 test-http2 test-http3 test-capsule \
      test-h3-parser test-h3-datagram test-h3-capsule test-h3-integration \
      test-cancel

test-certs:
	sh tests/make-test-certs.sh

clean-cache:
	rm -rf "$(FASL_CACHE)"

clean:
	rm -rf "$(BUILD_DIR)"

test-http1:
	$(RUN) --eval '(ql:quickload :cl-pnet-http1-tests)' \
	  --eval '(asdf:test-system :cl-pnet-http1-tests)' \
	  --eval '(uiop:quit 0)'

test-http2:
	$(RUN) --eval '(ql:quickload :cl-pnet-http2-tests)' \
	  --eval '(asdf:test-system :cl-pnet-http2-tests)' \
	  --eval '(uiop:quit 0)'

test-http3: test-certs
	$(RUN) --eval '(ql:quickload :cl-pnet-http3-tests)' \
	  --eval '(asdf:test-system :cl-pnet-http3-tests)' \
	  --eval '(uiop:quit 0)'

test-capsule: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-capsule.lisp

test-h3-parser: test-certs
	$(RUN) --load cl-pnet-http3/tests/run-parser-regressions.lisp

test-h3-datagram: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-h3-datagram.lisp

test-h3-capsule: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-h3-capsule.lisp

test-h3-integration: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-h3-integration.lisp

test-cancel: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-cancel.lisp

test-external-compliance: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-external-compliance.lisp

test-compliance-harness: test-certs
	$(RUN) --load cl-pnet-http3/tests/compliance-harness.lisp

interop-aioquic: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-interop-aioquic.lisp

interop-chromium: test-certs
	$(RUN) --load cl-pnet-http3/tests/test-interop-chromium.lisp
