#!/usr/bin/env bash
# InvoiceEscrow end-to-end demo on Aevum (testnet or local fork).
# Runs the full flow with real on-chain transactions and prints every receipt:
#   merchant creates invoice -> buyer funds escrow -> merchant marks delivered
#   -> buyer confirms receipt -> merchant gets paid.
#
# Usage（用法说明，已修正脚本文件名；仅使用测试私钥，切勿传入真实资金私钥）:
#   RPC_URL=http://127.0.0.1:8555 ESCROW=0x... MERCHANT_KEY=0x... BUYER_KEY=0x... \
#   BUYER=0x... TUSD8=0x456569838f1d43009A91ebA4263147Afd7233483 ./demo-escrow.sh
# All keys here are test-only. Never use a key that holds real funds.
set -euo pipefail

: "${RPC_URL:?set RPC_URL}"
: "${ESCROW:?set ESCROW}"
: "${MERCHANT_KEY:?set MERCHANT_KEY}"
: "${BUYER_KEY:?set BUYER_KEY}"
: "${BUYER:?set BUYER}"
TUSD8="${TUSD8:-0x456569838f1d43009A91ebA4263147Afd7233483}"
AMOUNT="${AMOUNT:-5000000}" # 5 tUSD8 (6 decimals)

MERCHANT=$(cast wallet address --private-key "$MERCHANT_KEY")
ID="0x$(openssl rand -hex 32)"
NOW=$(date +%s)
PAYBY=$((NOW + 86400))
DELIVERBY=$((NOW + 7 * 86400))

echo "== InvoiceEscrow demo =="
echo "RPC:       $RPC_URL"
echo "escrow:    $ESCROW"
echo "merchant:  $MERCHANT"
echo "buyer:     $BUYER"
echo "invoice:   $ID"
echo "amount:    $AMOUNT (5 tUSD8)"
echo

echo "--- balances before ---"
echo "buyer tUSD8:    $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$BUYER" --rpc-url "$RPC_URL")"
echo "merchant tUSD8: $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$MERCHANT" --rpc-url "$RPC_URL")"
echo "escrow tUSD8:   $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$ESCROW" --rpc-url "$RPC_URL")"
echo

echo "--- 1. merchant creates invoice ---"
cast send "$ESCROW" "createInvoice(bytes32,address,uint256,uint64,uint64)" \
  "$ID" "$BUYER" "$AMOUNT" "$PAYBY" "$DELIVERBY" \
  --rpc-url "$RPC_URL" --private-key "$MERCHANT_KEY" --legacy

echo "--- 2. buyer approves + funds escrow ---"
cast send "$TUSD8" "approve(address,uint256)" "$ESCROW" "$AMOUNT" \
  --rpc-url "$RPC_URL" --private-key "$BUYER_KEY" --legacy
cast send "$ESCROW" "pay(bytes32)" "$ID" \
  --rpc-url "$RPC_URL" --private-key "$BUYER_KEY" --legacy
echo "escrow tUSD8 after funding: $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$ESCROW" --rpc-url "$RPC_URL")"

echo "--- 3. merchant marks delivered ---"
cast send "$ESCROW" "markDelivered(bytes32)" "$ID" \
  --rpc-url "$RPC_URL" --private-key "$MERCHANT_KEY" --legacy

echo "--- 4. buyer confirms receipt -> merchant paid ---"
cast send "$ESCROW" "confirmReceipt(bytes32)" "$ID" \
  --rpc-url "$RPC_URL" --private-key "$BUYER_KEY" --legacy

echo
echo "--- balances after ---"
echo "buyer tUSD8:    $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$BUYER" --rpc-url "$RPC_URL")"
echo "merchant tUSD8: $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$MERCHANT" --rpc-url "$RPC_URL")"
echo "escrow tUSD8:   $(cast call "$TUSD8" "balanceOf(address)(uint256)" "$ESCROW" --rpc-url "$RPC_URL")"
echo
echo "invoice: $ID"
echo "escrow:  $ESCROW"
echo "demo complete."
