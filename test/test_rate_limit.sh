#!/bin/bash

# HAProxy 速率限制測試腳本
# 根據 haproxy.cfg 的設定：每 10 秒超過 100 次請求將觸發 429 (Too Many Requests)

URL="http://localhost:80/"
TOTAL_REQUESTS=120
CONCURRENCY=10

echo "開始測試：發送 ${TOTAL_REQUESTS} 個請求至 ${URL}"
echo "預期：前 100 個請求應為 200/404，之後的請求應為 429 Too Many Requests"
echo "=========================================="

# 計數器
STATUS_200=0
STATUS_429=0
STATUS_OTHER=0

# 發送測試請求
for ((i=1; i<=TOTAL_REQUESTS; i++)); do
    # 併發發送請求
    (
        STATUS=$(curl -s -o /dev/null -w "%{http_code}" "$URL")
        if [ "$STATUS" -eq 200 ] || [ "$STATUS" -eq 404 ]; then
            echo "Request #$i: HTTP $STATUS (Safe)"
        elif [ "$STATUS" -eq 429 ]; then
            echo "Request #$i: HTTP 429 (Rate Limited!)"
        else
            echo "Request #$i: HTTP $STATUS (Other)"
        fi
    ) &
    
    # 控制併發數量
    if (( i % CONCURRENCY == 0 )); then
        wait
    fi
done

wait

echo "=========================================="
echo "測試完成。"
