#!/usr/bin/env bash
# Aevum InvoiceEscrow demo - recording version.
# Same on-chain flow as demo-escrow.sh, paced for a legible video.
# Test keys only (anvil defaults, local fork). Never use with real funds.
set -u
export PATH="$HOME/.foundry/bin:$PATH"
RPC_URL=http://127.0.0.1:8555
ESCROW=0x0DC2410e18ae8b5a0FAFfb77227b2290Bec6f080
MERCHANT_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
BUYER_KEY=0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d
BUYER=0x70997970C51812dc3A010C7d01b50e0d17dc79C8
TUSD8=0x456569838f1d43009A91ebA4263147Afd7233483
AMOUNT=5000000

MERCHANT=$(cast wallet address --private-key "$MERCHANT_KEY")
ID="0x$(openssl rand -hex 32)"
NOW=$(date +%s)
PAYBY=$((NOW + 86400))
DELIVERBY=$((NOW + 7 * 86400))

bal() { cast call "$TUSD8" "balanceOf(address)(uint256)" "$1" --rpc-url "$RPC_URL" 2>/dev/null | awk '{print $1}'; }

send() {
  local desc="$1"; shift
  echo ">>> $desc"
  local out tx st
  out=$(cast send "$@" --rpc-url "$RPC_URL" --private-key "$CURRENT_KEY" --legacy 2>&1)
  tx=$(echo "$out" | grep -oE "transactionHash +0x[0-9a-fA-F]{64}" | awk '{print $2}')
  st=$(echo "$out" | grep -oE "status +[01]" | awk '{print $2}')
  if [ -n "$tx" ]; then echo "    tx: $tx   status: ${st:-?}"; else echo "$out" | tail -3; fi
  echo
}

clear
echo "=================================================="
echo "  Aevum Invoice + Escrow - live demo"
echo "  InvoiceEscrow on local Aevum testnet fork"
echo "  chain 440050 (fork of Aevum testnet 44005)"
echo "=================================================="
echo "escrow:   $ESCROW"
echo "merchant: $MERCHANT"
echo "buyer:    $BUYER"
echo "amount:   5 tUSD8"
echo
sleep 10

echo "--- balances before ---"
echo "buyer tUSD8:    $(bal $BUYER)"
echo "merchant tUSD8: $(bal $MERCHANT)"
echo "escrow tUSD8:   $(bal $ESCROW)"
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
echo "escrow tUSD8 after funding: $(bal $ESCROW)"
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
echo "buyer tUSD8:    $(bal $BUYER)"
echo "merchant tUSD8: $(bal $MERCHANT)"
echo "escrow tUSD8:   $(bal $ESCROW)"
echo
echo "invoice: $ID"
echo "escrow:  $ESCROW"
echo
echo "Demo complete: 5 tUSD8 moved buyer -> escrow -> merchant."
sleep 10
