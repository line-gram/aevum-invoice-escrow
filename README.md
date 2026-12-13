# InvoiceEscrow — stablecoin invoices with escrow on Aevum

**Aevum Builder Challenge #1** submission. A merchant opens an invoice, the buyer
pays tUSD8 into escrow, and the money releases to the merchant only when the
buyer confirms receipt (or the dispute window passes undisputed). If the goods
never arrive, the buyer gets a refund instead of the merchant keeping the money
— the missing piece in a plain checkout.

Built on the [Aevum Starter Kit](https://github.com/qday-io/aevum-starter-kit)
(MIT, © 2026 PQA Labs). The kit's `Checkout`, web app, examples and
`@aevum-kit/aevum` package are kept as the base; `InvoiceEscrow` is the new
piece. See [NOTICE.md](NOTICE.md) for third-party licenses.

## Why escrow

A plain checkout sends the buyer's stablecoins straight to the merchant. If the
order never ships, the buyer has no on-chain recourse. InvoiceEscrow locks the
payment in the contract until delivery is confirmed:

```
merchant -- createInvoice(id, buyer, amount, payBy, deliverBy) --> InvoiceEscrow
buyer    -- approve + pay(id) ---------------------------------> funds locked
merchant -- markDelivered(id) ---------------------------------> dispute window opens (3 days)
buyer    -- confirmReceipt(id) --------------------------------> merchant paid
   ...or no dispute in 3 days --> merchant claims with claimAfterDisputeWindow(id)
   ...or buyer disputes -------> arbiter rules: release or refund
   ...or merchant refunds anytime while funds are locked
   ...or delivery deadline missed --> buyer reclaims with refundAfterDeliveryDeadline(id)
```

Gasless payments work too: the buyer signs an EIP-3009
`ReceiveWithAuthorization` off-chain and anyone (a relayer, the merchant)
submits `payWithAuthorization`. The signed nonce is bound to the invoice id,
so a signature cannot be replayed for another invoice.

## Contracts

| | |
|---|---|
| Network | QDay Aevum Testnet, chain `44005` |
| RPC | `https://rpc-test.qday.info` (HTTPS only, no WebSocket) |
| tUSD8 | [`0x456569838f1d43009A91ebA4263147Afd7233483`](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483), 6 decimals, EIP-2612 / EIP-3009 |
| Gas token | tQDAY, about 1 gwei |
| EVM | **Shanghai** — no Cancun opcodes (`evm_version = "shanghai"` in `contracts/foundry.toml`) |
| Escrow | `contracts/src/InvoiceEscrow.sol` — deployed address + tx hashes below |
| Checkout (kit) | `contracts/src/Checkout.sol` |

### Deployed on Aevum testnet (44005)

Deployed 2026-12-10 from commit [`eb8c63d`](https://github.com/line-gram/aevum-invoice-escrow/commit/eb8c63d) (deployment receipt archived in [`contracts/broadcast/DeployEscrow.s.sol/44005/run-latest.json`](contracts/broadcast/DeployEscrow.s.sol/44005/run-latest.json)).

- **InvoiceEscrow:** [`0xEf96f1Bc743f9E8D6F20A0c1885cdD2DCE61c283`](https://explorer-test.qday.info/address/0xEf96f1Bc743f9E8D6F20A0c1885cdD2DCE61c283)
- **Deploy tx:** [`0x08be06a77dad486673b28673f06f090269fa865570d4bc355959048500b7a1a7`](https://explorer-test.qday.info/tx/0x08be06a77dad486673b28673f06f090269fa865570d4bc355959048500b7a1a7), block 5346897, 1,263,141 gas at 1 gwei
- **Merchant / arbiter:** [`0xc391c0F8EF1F3Cf944a231Ec80B40adba9f5Ed4D`](https://explorer-test.qday.info/address/0xc391c0F8EF1F3Cf944a231Ec80B40adba9f5Ed4D) (test-only deploy wallet; `DeployEscrow.s.sol` also supports setting a separate `ARBITER` env var)
- **Token:** real tUSD8 [`0x456569838f1d43009A91ebA4263147Afd7233483`](https://explorer-test.qday.info/address/0x456569838f1d43009A91ebA4263147Afd7233483) (verified on-chain)
- **Source commit:** [`eb8c63d`](https://github.com/line-gram/aevum-invoice-escrow/commit/eb8c63d) (this repo — the commit the contract was deployed from)
- **Deployment broadcast:** [`contracts/broadcast/DeployEscrow.s.sol/44005/run-latest.json`](contracts/broadcast/DeployEscrow.s.sol/44005/run-latest.json)
- **Explorer verification:** the explorer's verifier is not working yet, so the
  contract address + exact source commit + broadcast receipt above are the verification path.

**Live testnet interaction:** invoice
`0xc5605715f4606e69e7fd9036a070b143f908744369a1117b488bb414e6ecae02`
created on-chain on [`0xEf96f1Bc743f9E8D6F20A0c1885cdD2DCE61c283`](https://explorer-test.qday.info/address/0xEf96f1Bc743f9E8D6F20A0c1885cdD2DCE61c283) via
[`0x30ec98b7af83b5fe081a076f64310fdae676c073e68bc081bd7ed42612d6939d`](https://explorer-test.qday.info/tx/0x30ec98b7af83b5fe081a076f64310fdae676c073e68bc081bd7ed42612d6939d)
(block 5348353, status 1). The full pay → deliver → confirm flow is
demonstrated against the same contract on a local fork of Aevum in
[`demo.mp4`](demo.mp4) — the testnet payment step is blocked because no
tUSD8 is available to the deploy wallet (see below).

**tUSD8 on testnet:** the deploy wallet holds 0 tUSD8. tUSD8 minting is
controlled by the QDay master minter (`0x4d4b7031D35B74215bebe33F6AF6e682Ea99d0b1`);
the deploy wallet is not a minter, so it cannot mint. The Discord faucet
(1 tQDAY + 5 tUSD8) requires a 30+ day old Discord account, and the
community faucet used here gives tQDAY only. If tUSD8 arrives, the full
flow can be replayed on testnet with [`demo-escrow.sh`](demo-escrow.sh).

## Quickstart

You need [Node 22+](https://nodejs.org), [pnpm](https://pnpm.io/installation)
and [Foundry](https://book.getfoundry.sh/getting-started/installation).

```bash
git clone --recursive https://github.com/line-gram/aevum-invoice-escrow.git
cd aevum-invoice-escrow
make install          # Solidity libs + JS packages
make check            # build, Shanghai opcode check, unit tests, fork tests, typecheck
```

### Run the whole flow on a local copy of Aevum (no funds needed)

```bash
# terminal 1: local copy of Aevum testnet on 127.0.0.1:8555 (chain 440050)
make fork

# terminal 2: deploy InvoiceEscrow and give yourself test money
make deploy-escrow-fork                     # prints the escrow address (pass ARBITER=0x... if demoing disputes locally)
make deal TO=<your wallet address>          # 100 tUSD8 + 10 tQDAY, on the fork only

# terminal 3: end-to-end demo (create -> fund -> deliver -> confirm -> merchant paid)
RPC_URL=http://127.0.0.1:8555 ESCROW=<address> \
  MERCHANT_KEY=<anvil key 0> BUYER_KEY=<anvil key 1> BUYER=<buyer address> \
  ./demo-escrow.sh
```

Anvil's default test keys are public — local fork only, never on a real network.

### Deploy to Aevum testnet

```bash
cast wallet import aevum-deployer --interactive   # paste the key of a TEST wallet
# fund it from the faucet (see below), then:
make deploy-escrow-aevum ACCOUNT=aevum-deployer  # uses real tUSD8
```

Use a wallet made only for testing. Never paste a private key into chat, an
issue, or a committed file.

### Get test tokens

- **Discord faucet (for Builder Challenge participants):** join the
  [QDay Discord](https://discord.gg/bYPhjmrSfK), react ✅ in `#verify`, then
  run `/faucet <your address>`. You get **1 tQDAY + 5 tUSD8**, once per Discord
  account and once per address.
- **Web faucet:** https://faucet.qday.info — 5 tQDAY per claim, needs a small
  Ethereum mainnet balance on the recipient; tQDAY only, no tUSD8.

## Tests

```bash
make test        # unit + fuzz tests, local only (24 escrow + 11 checkout, each incl. 1 fuzz)
make test-fork   # 3 escrow + 3 checkout fork tests against the REAL tUSD8 on a local fork of Aevum
```

- `contracts/test/InvoiceEscrow.t.sol` — happy path, claim after the dispute
  window, dispute → arbiter refund / release, merchant refund, delivery-deadline
  refund, pay-deadline and permission reverts, gasless `payWithAuthorization`,
  fuzz over the full happy path.
- `contracts/test/fork/EscrowFork.t.sol` — full escrow flow, gasless pay →
  dispute → refund, and claim after the dispute window, all against real tUSD8.

## What I learned / what differs from Ethereum

- **Shanghai EVM:** Cancun opcodes don't exist; `make build` runs
  `tools/check-shanghai.mjs` to catch them. A plain `anvil --fork-url` runs
  Cancun, so always pass `--hardfork shanghai` (the Makefile does).
- **1,000-block log limit** on `eth_getLogs` — chunk reads with `getLogsChunked`.
- **No WebSocket RPC** — poll over HTTPS.
- **Explorer verification is not working yet** — the submission links the
  contract address + exact source commit instead.
- **Legacy transactions** — `--legacy` in `forge script`, `type: "legacy"` in viem.

## License

MIT. See [LICENSE](LICENSE). Based on Aevum Starter Kit (MIT, PQA Labs).
