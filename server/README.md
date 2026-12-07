# FlashDesk Server

FlashDesk 的自托管服务端，基于 [RustDesk Server](https://github.com/rustdesk/rustdesk-server)（AGPL-3.0）。

## 组件

| 组件 | 说明 | 端口 |
|---|---|---|
| `hbbs` | ID / 打洞协调服务器 | 21115、21116（TCP/UDP）、21118 |
| `hbbr` | 中继服务器 | 21117、21119 |
| `flashdesk-utils` | 命令行工具（生成/校验密钥对、连接诊断） | — |
| `account-api` | 账号服务（注册、登录、地址簿、按键映射） | 21114 |

## 编译

```bash
cargo build --release
```

`target/release` 下生成 `hbbs`、`hbbr`、`flashdesk-utils`。

账号服务是 `account-server/` 下的独立 crate（axum 0.8 + rusqlite，有自己的 `Cargo.lock`）：

```bash
cd account-server && cargo build --release
```

## 部署

`docker-compose.yml` 同时定义了 hbbs、hbbr 和账号服务。两个镜像都从源码构建：

```bash
docker build -f docker/Dockerfile.source -t flashdesk-server:latest .
docker build -t flashdesk-account-api:latest ./account-server
docker compose up -d
```

`docker/Dockerfile.source` 在 `rust:1-bookworm` 中编译 hbbs、hbbr、`flashdesk-utils`，运行镜像为 `debian:bookworm-slim`；账号服务镜像由 `account-server/Dockerfile` 构建。

## 客户端默认服务器

- API：`https://flashdesk.xiashisong.cn`
- rendezvous / relay：`flashdesk.xiashisong.cn`

## License

AGPL-3.0。`LICENSE` 与 `debian/copyright` 保留上游 RustDesk 版权声明。
