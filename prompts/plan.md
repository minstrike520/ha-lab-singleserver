# **單機伺服器系統設計：以 HAProxy 為中心**

這套系統展示了如何在單一主機上，透過 HAProxy 實現專業級的流量管理。

## **1\. 目標機能實作說明**

* **SSL 集中管理**：所有憑證放在 HAProxy，後端服務僅需執行簡單的 HTTP。  
* **服務分流**：根據 URL 路徑（/api vs /）將流量導向不同容器。  
* **藍綠部署**：透過調整後端伺服器的 weight (權重) 或 check 狀態，實現無感換版。  
* **限流 (Rate Limiting)**：防止單一 IP 惡意攻擊，保護單機有限的 CPU 資源。

## **2\. HAProxy 核心設定檔 (haproxy.cfg)**

global  
    log /dev/log local0  
    log /dev/log local1 notice  
    maxconn 2000  
    \# SSL 憑證存放路徑 (請更換為實際路徑)  
    \# tune.ssl.default-dh-param 2048

defaults  
    log     global  
    mode    http  
    option  httplog  
    option  dontlognull  
    timeout connect 5000  
    timeout client  50000  
    timeout server  50000

\# \--- 狀態統計頁面 \---  
listen stats  
    bind \*:8404  
    stats enable  
    stats uri /monitor  
    stats refresh 5s  
    stats admin if LOCALHOST

\# \--- 主要流量入口 (Frontend) \---  
frontend main\_gateway  
    bind \*:80  
    \# 自動將 HTTP 轉向 HTTPS (若已配置 SSL)  
    \# redirect scheme https code 301 if \!{ ssl\_fc }  
      
    \# SSL 配置範例 (需有 .pem 檔案)  
    \# bind \*:443 ssl crt /etc/ssl/certs/mysite.pem

    \# 1\. 限流邏輯 (Rate Limiting)  
    \# 建立一個 Table 紀錄 IP，每 10 秒為一個週期  
    stick-table type ip size 100k expire 30s store http\_req\_rate(10s)  
    \# 如果 10 秒內請求超過 100 次，暫時封鎖 (回傳 429\)  
    http-request track-sc0 src  
    http-request deny deny\_status 429 if { sc0\_http\_req\_rate(main\_gateway) gt 100 }

    \# 2\. 服務分流 ACL  
    acl is\_api path\_beg /api  
      
    \# 導向不同後端  
    use\_backend api\_service if is\_api  
    default\_backend web\_cluster

\# \--- API 服務後端 \---  
backend api\_service  
    balance roundrobin  
    \# 這裡的 'api\_app' 是 Docker 內部的容器名稱  
    server api\_1 api\_app:3000 check

\# \--- Web 服務後端 (藍綠部署) \---  
backend web\_cluster  
    balance roundrobin  
    option httpchk GET /health  
      
    \# 藍綠部署控制：  
    \# 正常時：blue 權重 100, green 權重 0  
    \# 切換時：修改權重或使用 'maintenance' 模式  
    server web\_blue  web\_blue:80  check weight 100  
    server web\_green web\_green:80 check weight 0

## **3\. Docker Compose 部署檔 (docker-compose.yml)**

version: '3.8'

services:  
  \# HAProxy 核心  
  haproxy:  
    image: haproxy:2.8  
    ports:  
      \- "80:80"  
      \- "443:443"  
      \- "8404:8404"  
    volumes:  
      \- ./haproxy.cfg:/usr/local/etc/haproxy/haproxy.cfg:ro  
    networks:  
      \- app\_net

  \# API 服務  
  api\_app:  
    image: node:18-alpine  
    command: \["node", "-e", "const http \= require('http'); http.createServer((req, res) \=\> res.end('API Response')).listen(3000)"\]  
    networks:  
      \- app\_net

  \# Web 服務 \- 藍色 (目前版本)  
  web\_blue:  
    image: nginx:alpine  
    volumes:  
      \- ./blue\_content:/usr/share/nginx/html:ro  
    networks:  
      \- app\_net

  \# Web 服務 \- 綠色 (新版本)  
  web\_green:  
    image: nginx:alpine  
    volumes:  
      \- ./green\_content:/usr/share/nginx/html:ro  
    networks:  
      \- app\_net

networks:  
  app\_net:  
    driver: bridge

## **4\. 實作指南**

### **如何進行「藍綠部署」切換？**

當您準備好發布新版本到 web\_green 時：

1. **測試**：您可以透過 HAProxy 的 Stats 頁面或特定 Header 測試 web\_green 是否正常。  
2. **切換**：修改 haproxy.cfg，將 web\_blue 的 weight 設為 0，web\_green 設為 100。  
3. **重載**：執行 docker kill \-s HUP \<haproxy\_container\_id\>。HAProxy 支持 **Soft Reload**，這會在不中斷任何現有連線的情況下更換設定，達到真正的「零停機」。

### **如何處理 SSL？**

在單機環境下，建議使用 **Certbot (Let's Encrypt)**：

1. 在主機上取得憑證。  
2. 將 fullchain.pem 與 privkey.pem 合併為一個 .pem 檔。  
3. 掛載到 HAProxy 容器內，並在 frontend 開啟 ssl crt 指令。

### **限流的好處**

這套設定中，我們設定了 10 秒內超過 100 次請求即阻擋。這對於單機伺服器至關重要，因為單機的頻寬與 CPU 很容易被單一惡意 IP 耗盡。HAProxy 會在流量到達 Node.js 或 Nginx 之前就將其攔截。
