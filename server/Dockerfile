FROM golang:1.27.5-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY main.go ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /fin-sync . \
    && mkdir -p /service-data

FROM scratch
COPY --from=build /fin-sync /fin-sync
COPY --from=build --chown=65532:65532 /service-data /data
USER 65532:65532
EXPOSE 8080
VOLUME ["/data"]
ENTRYPOINT ["/fin-sync"]
