# Third-party notices

Aevum Invoice Escrow is MIT licensed (see [LICENSE](LICENSE)). It is built on the
[Aevum Starter Kit](https://github.com/qday-io/aevum-starter-kit) (MIT, © 2026 PQA Labs)
and uses the open-source projects below.

The Solidity libraries under `contracts/lib/` are vendored directly in this repository
(not git submodules) together with their original license files (`LICENSE`, `LICENSE-MIT`,
`LICENSE-APACHE`). The JavaScript packages are installed from npm and are not copied into
this repository.

## Base template

| Project | License | Source |
|---|---|---|
| Aevum Starter Kit (© 2026 PQA Labs) | MIT | https://github.com/qday-io/aevum-starter-kit |

## Solidity libraries (`contracts/lib`, vendored)

| Project | Version | License | Source |
|---|---|---|---|
| forge-std | v1.9.6 | MIT or Apache-2.0 | https://github.com/foundry-rs/forge-std |
| OpenZeppelin Contracts | v5.1.0 | MIT | https://github.com/OpenZeppelin/openzeppelin-contracts |

## JavaScript packages (direct dependencies)

| Package | Version | License | Used in |
|---|---|---|---|
| next | 16.4.3 | MIT | web |
| react, react-dom | 19.2.0 | MIT | web |
| @rainbow-me/rainbowkit | 2.2.11 | MIT | web |
| wagmi | 2.19.5 | MIT | web |
| @tanstack/react-query | 5.90.2 | MIT | web |
| viem | 2.57.12 | MIT | web, examples, packages/aevum |
| tsx | 4.23.15 | MIT | examples (dev) |
| typescript | 5.9.3 | Apache-2.0 | all (dev) |

Their own dependencies carry their own licenses. To list them all, run `pnpm licenses list` in the repo root.
