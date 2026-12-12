# ![DoH 服务器（及 ODoH 服务器）](logo.png)

[![许可证：MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![Rust](https://img.shields.io/badge/rust-%23000000.svg?style=flat&logo=rust&logoColor=white)](https://www.rust-lang.org/)
[![Crates.io](https://img.shields.io/crates/v/doh-proxy.svg)](https://crates.io/crates/doh-proxy)

`doh-proxy` 是一个快速、安全的 DoH（DNS-over-HTTPS）和 ODoH（Oblivious DoH）服务器。

它使用 Rust 编写，自 2018 年 2 月起已在生产环境中持续使用。`doh-proxy` 本身不执行 DNS 解析，而是部署在现有 DNS 解析器之前，为其提供 DoH 和 ODoH 接入能力。

以下示例使用 Podman；如果使用 Docker，将命令中的 `podman` 替换为 `docker` 即可。

## 搭配 Nginx 反向代理使用

由 Nginx 终止 TLS 时，容器只需在内部监听 HTTP 端口。为防止未加密的 DoH 服务被直接暴露，必须将容器端口仅发布到宿主机回环地址：

```bash
podman run -d \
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

> 不要使用 `-p 3000:3000` 将服务发布到所有网络接口，否则客户端可以绕过 Nginx 直接访问未加密的 DoH 服务。

## 独立运行 DoH 服务器

挂载 HTTPS 证书和私钥后，容器可以独立提供 HTTPS 服务。容器内默认监听 `0.0.0.0:8443`，因此将宿主机的 `443` 端口映射到容器的 `8443` 端口：

```bash
podman run -d \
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

> 镜像默认以 UID/GID `65534` 运行，因此挂载的证书和私钥必须对容器内该用户可读。
>
> 如果私钥仅允许宿主机 root 读取，请调整证书文件权限，或使用支持 UID 映射的挂载方式。

## 环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `DOH_HOSTNAME` | 必填 | DoH 服务对外使用的主机名。 |
| `DOH_SERVER_ADDRESS` | `9.9.9.9:53` | 上游 DNS 解析器地址。可使用逗号分隔多个地址以启用负载均衡。 |
| `DOH_LISTEN_ADDRESS` | 反向代理模式为 `0.0.0.0:3000`；HTTPS 模式为 `0.0.0.0:8443` | `doh-proxy` 在容器内的监听地址。 |
| `DOH_PATH` | `/dns-query` | DoH 请求路径，必须以 `/` 开头。 |
| `DOH_TLS_CERT_PATH` | 未设置 | HTTPS 证书文件的绝对路径。 |
| `DOH_TLS_CERT_KEY_PATH` | 未设置 | HTTPS 私钥文件的绝对路径。 |
| `DOH_PUBLIC_ADDRESS` | 未设置 | 对外公布的服务器地址，透传为 `-g` 参数。 |
| `DOH_PUBLIC_PORT` | 未设置 | 对外公布的端口，透传为 `-j` 参数，范围为 `1-65535`。 |
| `DOH_MAX_CLIENTS` | 未设置 | 最大客户端数量，透传为 `-c` 参数，必须为非负整数。 |
| `DOH_MAX_CONCURRENT` | 未设置 | 最大并发数，透传为 `-C` 参数，必须为非负整数。 |
| `DOH_TIMEOUT` | 未设置 | 超时时间，透传为 `-t` 参数，必须为非负整数。 |

`DOH_TLS_CERT_PATH` 和 `DOH_TLS_CERT_KEY_PATH` 必须同时设置；只设置其中一项时，容器会拒绝启动。

## 多上游负载均衡

`DOH_SERVER_ADDRESS` 支持以逗号分隔多个 DNS 上游；地址之间不能包含空格。设置多个上游时，容器会在内部启动 `dnsdist`，仅监听 `127.0.0.1:5353`，并将请求按默认的 `leastOutstanding` 策略分配到未完成请求最少的上游。只设置一个上游时不会启用额外组件。

```bash
podman run -d \
  --name doh-server \
  --restart=unless-stopped \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  -p 127.0.0.1:3000:3000 \
  -e DOH_HOSTNAME=sdns.ixnic.net \
  -e DOH_SERVER_ADDRESS=8.8.8.8:53,1.1.1.1:53,9.9.9.9:53 \
  -e DOH_PATH=/dns-query \
  docker.io/xlousp/doh-server:latest
```

`dnsdist` 会在多个上游之间进行负载均衡，并在上游变为不可用时避开该上游。

## 安全说明

- 镜像默认以非 root 用户 UID/GID `65534` 运行。
- 示例使用 `--cap-drop=ALL` 删除所有 Linux capabilities，并启用 `no-new-privileges`。
- 反向代理模式应始终使用 `-p 127.0.0.1:3000:3000`，不要将未加密端口暴露到公网。
- 独立 HTTPS 模式使用容器内非特权端口 `8443`，避免授予绑定低端口的 capability。
- 证书私钥应仅授予必要的读取权限，禁止使用全局可读权限。
- 多上游模式下的 `dnsdist` 只监听容器回环地址，不会额外暴露 DNS 端口。

## 上游项目

镜像中的 `doh-proxy` 来自 [DNSCrypt/doh-server](https://github.com/DNSCrypt/doh-server) 项目。
