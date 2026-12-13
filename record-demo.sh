#!/usr/bin/env bash
# Aevum InvoiceEscrow 演示脚本（录屏版）。
# 链上交互流程与 demo-escrow.sh 相同，增加了停顿以便清晰录制演示视频。
# 仅限测试私钥使用（例如本地 fork 上的 anvil 公开测试账户），切勿使用持有真实资金的私钥。
#
# 用法：
#   RPC_URL=http://127.0.0.1:8555 ESCROW=0x... MERCHANT_KEY=0x... BUYER_KEY=0x... ./record-demo.sh
#   # 也可通过第一个命令行参数传入 ESCROW 合约地址：
#   MERCHANT_KEY=0x... BUYER_KEY=0x... ./record-demo.sh 0x<InvoiceEscrow地址>
#   # 可选环境变量：RPC_URL（默认 http://127.0.0.1:8555）、BUYER（默认由 BUYER_KEY 推导）、
#   #              TUSD8（默认测试网 tUSD8 地址）、AMOUNT（默认 5000000，即 5 tUSD8）

# 开启严格模式：任意命令或链上交易失败即立即退出，避免失败后继续执行并误打印完成提示
set -euo pipefail
export PATH="$HOME/.foundry/bin:$PATH"

# 从环境变量（或首个位置参数）读取配置，禁止在脚本中硬编码私钥与临时 fork 合约地址
RPC_URL="${RPC_URL:-http://127.0.0.1:8555}"
ESCROW="${ESCROW:-${1:-}}"
: "${ESCROW:?请通过环境变量 ESCROW 或第一个参数传入 InvoiceEscrow 合约地址}"
: "${MERCHANT_KEY:?请通过环境变量 MERCHANT_KEY 传入商家测试私钥（本地 fork 可用 anvil 公开测试私钥）}"
: "${BUYER_KEY:?请通过环境变量 BUYER_KEY 传入买家测试私钥（本地 fork 可用 anvil 公开测试私钥）}"

TUSD8="${TUSD8:-0x456569838f1d43009A91ebA4263147Afd7233483}"
AMOUNT="${AMOUNT:-5000000}" # 默认 5 tUSD8（6 位精度）

# 根据传入私钥推导商家地址；若未显式提供 BUYER 地址则同步由 BUYER_KEY 推导
MERCHANT=$(cast wallet address --private-key "$MERCHANT_KEY")
BUYER="${BUYER:-$(cast wallet address --private-key "$BUYER_KEY")}"
# 生成随机 bytes32 发票 ID，并设置付款截止时间（+1 天）与交付截止时间（+7 天）
ID="0x$(openssl rand -hex 32)"
NOW=$(date +%s)
PAYBY=$((NOW + 86400))
DELIVERBY=$((NOW + 7 * 86400))

# 查询指定地址的 tUSD8 余额
bal() { cast call "$TUSD8" "balanceOf(address)(uint256)" "$1" --rpc-url "$RPC_URL" | awk '{print $1}'; }

# 发送链上交易并提取交易哈希与状态；若交易失败则输出完整报错并返回非零退出码触发 set -e
send() {
  local desc="$1"; shift
  echo ">>> $desc"
  local out tx st
  if ! out=$(cast send "$@" --rpc-url "$RPC_URL" --private-key "$CURRENT_KEY" --legacy 2>&1); then
    echo "$out" >&2
    return 1
  fi
  tx=$(echo "$out" | grep -oE "transactionHash +0x[0-9a-fA-F]{64}" | awk '{print $2}' || true)
  st=$(echo "$out" | grep -oE "status +[01]" | awk '{print $2}' || true)
  if [ -n "$tx" ]; then echo "    tx: $tx   status: ${st:-?}"; else echo "$out" | tail -3; fi
  echo
}

clear
echo "=================================================="
echo "  Aevum Invoice + Escrow - live demo"
echo "  InvoiceEscrow on local Aevum testnet fork"
echo "  chain 440050 (fork of Aevum testnet 44005)"
echo "=================================================="
echo "rpc:      $RPC_URL"
echo "escrow:   $ESCROW"
echo "merchant: $MERCHANT"
echo "buyer:    $BUYER"
echo "amount:   $AMOUNT (5 tUSD8 default)"
echo
sleep 10

echo "--- balances before ---"
echo "buyer tUSD8:    $(bal "$BUYER")"
echo "merchant tUSD8: $(bal "$MERCHANT")"
echo "escrow tUSD8:   $(bal "$ESCROW")"
echo
sleep 8

echo "=== Step 1: merchant creates invoice ==="
CURRENT_KEY="$MERCHANT_KEY"
send "createInvoice(id, buyer, 5 tUSD8, payBy +1d, deliverBy +7d)" \
  "$ESCROW" "createInvoice(bytes32,address,uint256,uint64,uint64)" \
  "$ID" "$BUYER" "$AMOUNT" "$PAYBY" "$DELIVERBY"
sleep 8

echo "=== Step 2: buyer approves tUSD8, then pays into escrow ==="
CURRENT_KEY="$BUYER_KEY"
send "approve escrow 5 tUSD8" \
  "$TUSD8" "approve(address,uint256)" "$ESCROW" "$AMOUNT"
sleep 5
send "pay invoice (funds locked in escrow)" \
  "$ESCROW" "pay(bytes32)" "$ID"
echo "escrow tUSD8 after funding: $(bal "$ESCROW")"
echo
sleep 8

echo "=== Step 3: merchant marks order delivered ==="
CURRENT_KEY="$MERCHANT_KEY"
send "markDelivered (opens 3-day dispute window)" \
  "$ESCROW" "markDelivered(bytes32)" "$ID"
sleep 8

echo "=== Step 4: buyer confirms receipt -> merchant paid ==="
CURRENT_KEY="$BUYER_KEY"
send "confirmReceipt (releases escrow to merchant)" \
  "$ESCROW" "confirmReceipt(bytes32)" "$ID"
sleep 8

echo "--- balances after ---"
echo "buyer tUSD8:    $(bal "$BUYER")"
echo "merchant tUSD8: $(bal "$MERCHANT")"
echo "escrow tUSD8:   $(bal "$ESCROW")"
echo
echo "invoice: $ID"
echo "escrow:  $ESCROW"
echo
echo "Demo complete: 5 tUSD8 moved buyer -> escrow -> merchant."
sleep 10
