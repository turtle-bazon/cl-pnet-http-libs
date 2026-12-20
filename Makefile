LISP            ?= sbcl
QUICKLISP_SETUP ?= $(HOME)/quicklisp/setup.lisp
LISP_NAME       := $(notdir $(LISP))

ifeq ($(LISP_NAME),sbcl)
LISP_BATCH_FLAGS ?= --non-interactive
LISP_HEAP_FLAGS  ?= --dynamic-space-size 4096
else ifeq ($(LISP_NAME),ecl)
LISP_BATCH_FLAGS ?= --norc
LISP_HEAP_FLAGS  ?=
else ifneq (,$(filter ccl lx86cl lx86cl64,$(LISP_NAME)))
CCL_DEFAULT_DIRECTORY ?= $(dir $(abspath $(LISP)))
export CCL_DEFAULT_DIRECTORY
LISP_BATCH_FLAGS ?= -n --batch
LISP_HEAP_FLAGS  ?=
else
LISP_BATCH_FLAGS ?= --non-interactive
LISP_HEAP_FLAGS  ?=
endif

LISP_FLAGS ?= $(LISP_HEAP_FLAGS)

BUILD_DIR ?= $(CURDIR)/build
FASL_CACHE ?= $(BUILD_DIR)/fasl/$(PNET_BACKEND)
ASDF_OUTPUT_TRANSLATIONS := (:output-translations (t ("$(FASL_CACHE)/" :implementation :**/ :*.*.*)) :ignore-inherited-configuration)
export ASDF_OUTPUT_TRANSLATIONS

PNET_BACKEND ?= puma
SSL_BACKEND ?= lisp
export PNET_BACKEND SSL_BACKEND

CL_PNET_ROOT ?= $(CURDIR)
CL_PNET_TEST_CERTS ?= $(BUILD_DIR)/test-certs
export CL_PNET_ROOT CL_PNET_TEST_CERTS

# Discover systems from this checkout with ASDF's source registry rather than
# Quicklisp local projects, which would write a system-index.txt into the tree.
ASDF_TREE = --eval '(asdf:initialize-source-registry (list :source-registry (list :tree "$(CURDIR)/") :inherit-configuration))'

RUN = $(LISP) $(LISP_FLAGS) $(LISP_BATCH_FLAGS) \
      --load $(QUICKLISP_SETUP) $(ASDF_TREE)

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
