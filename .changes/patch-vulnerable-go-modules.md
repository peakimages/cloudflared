---
type: maintenance
---

Added a check for Go modules of cloudflared with a known vulnerability, every two hours the upstream check scans the image with govulncheck and opens a pull request that patches them
