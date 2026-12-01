# fletch-rules

为 **Fletch** 内核（及 **Dart** 客户端）每日自动从**原始权威数据源**合成零拷贝规则包（`fletch.fgd.zst` + `ASN.mmdb`）的独立仓库，不依赖 `MetaCubeX/meta-rules-dat` 等第三方二次转发源。

## 产物清单（每次 Release）

- **`fletch.fgd.zst`**：由 `fletch geodata build-raw` 直接编译生成的 `FGD v2` 零拷贝 `mmap` 规则库（含全量 GeoSite 分类 + `@attr` 位图过滤 + 全球 GeoIP 与国内高精度 CN 路由段），经 `zstd -19` 压缩并通过 `fletch geodata unpack` 往返 SHA-256 校验。
- **`ASN.mmdb`**：用于 Fletch 按需动态 `mmap` 懒加载的 `IP-ASN` 自治系统号数据库（通过 `fletch geodata verify-asn` 实测校验）。
- **`SHA256SUMS.txt`**：所有发布产物的 SHA-256 摘要。

## 上游原始数据源

| 类别 | 原始权威源 |
| --- | --- |
| GeoSite 域名母库 | `v2fly/domain-list-community`（完整支持 `include:` / `@attr` / `@-attr` / `&affiliation` / `full:` / `keyword:` / `regexp:`） |
| 全球国家 GeoIP (v4/v6) | `sapics/ip-location-db`（CC0 RIR WHOIS + BGP CSV） |
| 中国大陆 `CN` 精确覆盖 | `APNIC delegated-apnic-latest` + `17mon/china_ip_list` + `gaoyifan/china-operator-ip` (`china6.txt`) |
| 常用服务专属 IP 段 | Cloudflare / Telegram / Google / AWS CloudFront / Fastly 官方 CIDR 接口 |
| ASN 数据库 | `sapics/ip-location-db` CC0 `asn.mmdb`（含 `P3TERX/GeoLite.mmdb` 兜底） |

## 首次启用步骤

1. 在 GitHub 创建仓库 `https://github.com/blakebill/fletch-rules`（公开仓库即可免费使用 GitHub Actions 与 jsDelivr CDN）。
2. 将本目录推送到 `main` 分支：
   ```bash
   cd d:\WorkFiles\Kernel\fletch-rules
   git init -b main
   git add .
   git commit -m "init: authoritative Fletch GeoData builder"
   git remote add origin https://github.com/blakebill/fletch-rules.git
   git push -u origin main
   ```
3. 推送后 GitHub Action 会自动触发首次构建并发布日期 Tag（如 `20261201`），之后每天北京时间 **04:30** 自动更新，并自动清理 14 天前的旧 Release。
4. Dart 客户端在 Fletch 模式下点击「更新 GeoData」即可直接拉取 `blakebill/fletch-rules` 最新 Release 的 `fletch.fgd.zst` 与 `ASN.mmdb`，并调用 `POST /fletch/geodata/reload` 完成零停机热切换。

## 自定义规则扩展

- 在 `custom/geosite/<分类名>.txt` 中放入域名规则（支持 `v2fly` 与 Clash `+.domain` / `DOMAIN-SUFFIX,` 语法），推送后自动合入 `fletch.fgd.zst`。
- 在 `custom/geoip/<分类名>.txt` 中放入 CIDR/IP 段，推送后自动合入或覆盖同名 GeoIP 分类。

## 本地手动试跑

```powershell
.\scripts\build-all.ps1 -FletchExe ..\fletch\target\release\fletch.exe
```
