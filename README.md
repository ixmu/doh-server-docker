# ![DoH server (and ODoH - Oblivious DoH server)](logo.png)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![Rust](https://img.shields.io/badge/rust-%23000000.svg?style=flat&logo=rust&logoColor=white)](https://www.rust-lang.org/)
[![Crates.io](https://img.shields.io/crates/v/doh-proxy.svg)](https://crates.io/crates/doh-proxy)

A fast and secure DoH (DNS-over-HTTPS) and ODoH (Oblivious DoH) server.

`doh-proxy` is written in Rust, and has been battle-tested in production since February 2018. It doesn't do DNS resolution on its own, but can sit in front of any DNS resolver in order to augment it with DoH support.

#搭配nginx反向代理使用

```podman run -d \
  --name doh-server \
  --restart=unless-stopped \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  -p 127.0.0.1:3000:3000 \
  -e DOH_HOSTNAME=sdns.ixnic.net \
  -e DOH_SERVER_ADDRESS=8.8.8.8:53 \
  -e DOH_PATH=/dns-query \
  docker.io/xlousp/doh-server:latest
```

> 反向代理模式下请始终将端口发布到宿主机回环地址，例如
> `-p 127.0.0.1:3000:3000`。不要使用 `-p 3000:3000`，否则会绕过
> Nginx 直接暴露未加密的 DoH 服务。

#独立运行DOH服务器

```podman run -d \
  --name doh-server \
  --restart=unless-stopped \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  -p 443:8443 \
  -v /opt/doh-server/certs:/certs:ro,Z \
  -e DOH_HOSTNAME=sdns.ixnic.net \
  -e DOH_SERVER_ADDRESS=8.8.8.8:53 \
  -e DOH_LISTEN_ADDRESS=0.0.0.0:8443 \
  -e DOH_PATH=/dns-query \
  -e DOH_TLS_CERT_PATH=/certs/fullchain.pem \
  -e DOH_TLS_CERT_KEY_PATH=/certs/privkey.pem \
  docker.io/xlousp/doh-server:latest
```

镜像默认以 UID/GID `65534` 运行。挂载的证书私钥必须对容器内该用户可读；
如果私钥仅允许宿主机 root 读取，请调整证书文件权限或使用支持 UID 映射的挂载方式。
