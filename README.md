# fletch-rules

Automated daily build pipeline that compiles **4-in-1 zero-copy GeoData archives** (`fletch.fgd.zst`) for the **Fletch** proxy kernel and **Dart** client directly from authoritative upstream raw sources.

## Release Assets

Each release publishes only two files:

- **`fletch.fgd.zst`**: A zstd-compressed (`-19`) `FGD v2` memory-mapped archive built via `fletch geodata build-raw`, unifying four datasets into a single file:
  1. **GeoSite**: Full domain categories with merged attribute bitset filtering.
  2. **Global Country GeoIP**: IPv4/IPv6 country routing tables (replaces standalone country databases).
  3. **Precision CN & Service GeoIP**: High-precision China mainland BGP CIDRs plus official service IP feeds.
  4. **Embedded `FASN` ASN Table**: 4096-byte page-aligned IPv4 (`/16` jump-table indexed) and IPv6 ASN ranges for demand-paged `O(1)` lookup with zero resident RAM overhead when `IP-ASN` / `SRC-IP-ASN` rules are unused (replaces standalone ASN databases).

  Every build is verified with `fletch geodata inspect`, `fletch geodata verify-asn`, and a full `fletch geodata unpack` round-trip SHA-256 check before publication.
- **`SHA256SUMS.txt`**: SHA-256 checksum for `fletch.fgd.zst`.

## Upstream Raw Data Sources

| Dataset | Authoritative Upstream Sources |
| --- | --- |
| GeoSite domains | `v2fly/domain-list-community` (full `include:`, attribute filtering, `&affiliation`, `full:`, `keyword:`, `regexp:`) |
| Global Country GeoIP (v4/v6) | `sapics/ip-location-db` (CC0 RIR WHOIS + BGP CSVs) |
| China Mainland `CN` GeoIP | `APNIC delegated-apnic-latest` + `17mon/china_ip_list` + `gaoyifan/china-operator-ip` (`china6.txt`) |
| Service GeoIP feeds | Official Cloudflare, Telegram, Google, AWS CloudFront, and Fastly CIDR feeds |
| Global ASN Table (v4/v6) | `sapics/ip-location-db` CC0 `asn-ipv4.csv` / `asn-ipv6.csv` (with `iptoasn` fallback) |

## Schedule & Live Hot-Reload

- GitHub Actions runs daily at **20:30 UTC (04:30 UTC+8)**, on manual `workflow_dispatch`, and on pushes to `main` touching `.github/workflows/build-rules.yml`, `scripts/**`, or `custom/**`.
- Releases are tagged by date (`YYYYMMDD`) and automatically pruned to retain the latest 14 releases.
- In Fletch mode, Dart fetches `fletch.fgd.zst`, verifies its SHA-256 checksum, unpacks it via `fletch geodata unpack`, and hot-swaps the active memory-mapped file without restarting via `POST /fletch/geodata/reload`.

## Custom Rule Overrides

- **GeoSite**: Add files under `custom/geosite/<category>.txt` (supports `v2fly` syntax as well as `+.example.com` and `DOMAIN-SUFFIX,example.com`).
- **GeoIP**: Add CIDR or IP-range files under `custom/geoip/<category>.txt` to extend or override a GeoIP category.

## Local Build

```powershell
.\scripts\build-all.ps1 -FletchExe ..\fletch\target\release\fletch.exe
```
