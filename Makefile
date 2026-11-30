GO_OS := $(shell go env GOOS)
GO_ARCH := $(shell go env GOARCH)

GIT_BRANCH := $(shell git symbolic-ref -q --short HEAD || git describe --tags --exact-match)

# -trimpath keeps the build machine's paths out of the binaries. -s -w drops the
# symbol table and debugger data, about 30% of a binary's size; stack traces,
# panics and pprof keep function names and line numbers.
GO_FLAGS := -trimpath -ldflags="-s -w"

.PHONY: all
all: generate test

.PHONY: test
test:
	@go test -cover ./...

# todo: Currently broken with Geyser proto definitions due to optional fields
# todo: Properly integrate buf's Connect. Generated code created by Claude as one-off
.PHONY: generate
generate:
	@rm -rf generated/*
	@docker run --rm -v $(PWD)/proto:/proto -v $(PWD)/generated:/generated/go ocp-protobuf-api-builder-go
	@mv $(PWD)/generated/github.com/code-payments/code-vm-indexer/generated/go/* $(PWD)/generated
	@rm -rf $(PWD)/generated/github.com

.PHONY: build-rpc
build-rpc:
	@GOOS=$(GO_OS) GOARCH=$(GO_ARCH) CGO_ENABLED=0 go build $(GO_FLAGS) -o build/$(GO_OS)-$(GO_ARCH)/rpc github.com/code-payments/code-vm-indexer/app/rpc

.PHONY: build-geyser
build-geyser:
	@GOOS=$(GO_OS) GOARCH=$(GO_ARCH) CGO_ENABLED=0 go build $(GO_FLAGS) -o build/$(GO_OS)-$(GO_ARCH)/geyser github.com/code-payments/code-vm-indexer/app/geyser

# Images are multi-arch (amd64 and arm64): x86 and Graviton hosts deploy the same
# tag and each pulls its own platform. Each image target builds its binary for
# both architectures itself.
.PHONY: build-rpc-image
build-rpc-image:
	@$(MAKE) --no-print-directory build-rpc GO_OS=linux GO_ARCH=amd64
	@$(MAKE) --no-print-directory build-rpc GO_OS=linux GO_ARCH=arm64
	@docker build -f Dockerfile.rpc --platform linux/amd64,linux/arm64 -t code-vm-indexer-rpc-service:$(GIT_BRANCH) .

.PHONY: build-geyser-image
build-geyser-image:
	@$(MAKE) --no-print-directory build-geyser GO_OS=linux GO_ARCH=amd64
	@$(MAKE) --no-print-directory build-geyser GO_OS=linux GO_ARCH=arm64
	@docker build -f Dockerfile.geyser --platform linux/amd64,linux/arm64 -t code-vm-indexer-geyser-service:$(GIT_BRANCH) .

.PHONY: run-rpc
run-rpc: build-rpc-image
	@docker run \
		--rm \
		-e APP_NAME=code-vm-indexer-rpc-service \
		-e DATA_STORAGE_TYPE=$(DATA_STORAGE_TYPE) \
		-e LISTEN_ADDRESS=:8086 \
		-e LOG_LEVEL=trace \
		-e POSTGRES_USER=$(POSTGRES_USER) \
		-e POSTGRES_PASSWORD=$(POSTGRES_PASSWORD) \
		-e POSTGRES_HOST=$(POSTGRES_HOST) \
		-e POSTGRES_PORT=$(POSTGRES_PORT) \
		-e POSTGRES_DB_NAME=$(POSTGRES_DB_NAME) \
		-e RAM_TABLE_NAME=$(RAM_TABLE_NAME) \
		-p 8086:8086 \
		code-vm-indexer-rpc-service:$(GIT_BRANCH)

.PHONY: run-geyser
run-geyser: build-geyser-image
	@docker run \
		--rm \
		-e APP_NAME=code-vm-indexer-geyser-service \
		-e DATA_STORAGE_TYPE=$(DATA_STORAGE_TYPE) \
		-e GEYSER_WORKER_GRPC_PLUGIN_ENDPOINT=$(GEYSER_WORKER_GRPC_PLUGIN_ENDPOINT) \
		-e GEYSER_WORKER_PROGRAM_UPDATE_WORKER_COUNT=4 \
		-e POSTGRES_USER=$(POSTGRES_USER) \
		-e POSTGRES_PASSWORD=$(POSTGRES_PASSWORD) \
		-e POSTGRES_HOST=$(POSTGRES_HOST) \
		-e POSTGRES_PORT=$(POSTGRES_PORT) \
		-e POSTGRES_DB_NAME=$(POSTGRES_DB_NAME) \
		-e RAM_TABLE_NAME=$(RAM_TABLE_NAME) \
		-e SOLANA_PRIMARY_RPC_ENDPOINT=$(SOLANA_PRIMARY_RPC_ENDPOINT) \
		-e LOG_LEVEL=trace \
		code-vm-indexer-geyser-service:$(GIT_BRANCH)
