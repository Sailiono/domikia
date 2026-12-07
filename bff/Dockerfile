FROM golang:1.25-alpine AS builder

WORKDIR /src/bff
COPY bff/go.mod bff/go.sum ./
RUN go mod download

COPY bff/ ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/domikia-bff ./cmd/domikia-bff

FROM alpine:3.22

RUN apk add --no-cache ca-certificates tzdata \
    && addgroup -S domikia \
    && adduser -S -G domikia -h /app domikia \
    && mkdir -p /data/models /app/contract/fixtures \
    && chown -R domikia:domikia /data /app

WORKDIR /app
COPY LICENSE NOTICE THIRD_PARTY_LICENSES /app/
COPY --from=builder /out/domikia-bff /usr/local/bin/domikia-bff
COPY bff/config.docker.example.yaml /app/config.example.yaml
COPY contract/fixtures/snapshot_demo.json /app/contract/fixtures/snapshot_demo.json

ENV TZ=UTC

USER domikia
VOLUME ["/data"]
EXPOSE 8090

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8090/v1/healthz || exit 1

ENTRYPOINT ["/usr/local/bin/domikia-bff"]
CMD ["--config", "/app/config.example.yaml", "--demo", "--demo-fixture", "/app/contract/fixtures/snapshot_demo.json"]
