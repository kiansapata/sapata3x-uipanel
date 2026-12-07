FROM golang:1.26-alpine AS builder
ARG XUI_TAG=v2.9.4
ARG TARGETARCH
RUN apk add --no-cache build-base gcc git curl unzip bash
WORKDIR /app
RUN git clone --depth 1 --branch ${XUI_TAG} https://github.com/MHSanaei/3x-ui.git .
COPY subpage.html web/html/settings/panel/subscription/subpage.html
COPY index.html web/html/index.html
ENV CGO_ENABLED=1 CGO_CFLAGS="-D_LARGEFILE64_SOURCE"
RUN go build -ldflags "-w -s" -o build/x-ui main.go && ./DockerInit.sh "$TARGETARCH"

FROM caddy:2-alpine AS caddy

FROM alpine:3.20
ENV TZ=Asia/Tehran XUI_ENABLE_FAIL2BAN=false
RUN apk add --no-cache ca-certificates tzdata bash curl sqlite util-linux
WORKDIR /app
COPY --from=builder /app/build/ /app/
COPY --from=builder /app/x-ui.sh /usr/bin/x-ui
COPY --from=caddy /usr/bin/caddy /usr/bin/caddy
COPY Caddyfile /etc/caddy/Caddyfile
COPY entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/entrypoint.sh /app/x-ui /usr/bin/x-ui
VOLUME ["/etc/x-ui"]
EXPOSE 8080
ENTRYPOINT ["/app/entrypoint.sh"]
