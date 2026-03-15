# SourceRank

SourceRank is a Clarity smart contract deployed on the Stacks blockchain that streamlines supplier and vendor selection through fully on-chain bid scoring, shortlisting, and award governance. Every stage of the procurement lifecycle — from publishing a Request for Quotation (RFQ) to awarding a contract — is recorded and enforced on-chain, eliminating manual coordination and reducing the risk of bias or error.

---

## Table of Contents

- [Features](#features)
- [Roles](#roles)
- [Contract Architecture](#contract-architecture)
- [Error Codes](#error-codes)
- [RFQ Lifecycle](#rfq-lifecycle)
- [Contract Functions](#contract-functions)
  - [Owner: Access Control](#owner-access-control)
  - [Vendor Registration](#vendor-registration)
  - [Manager: RFQ Management](#manager-rfq-management)
  - [Manager: Evaluator Assignment](#manager-evaluator-assignment)
  - [Vendor: Bid Submission](#vendor-bid-submission)
  - [Evaluator: Bid Scoring](#evaluator-bid-scoring)
  - [Manager: Shortlisting and Rejection](#manager-shortlisting-and-rejection)
  - [Approver: Contract Award](#approver-contract-award)
  - [Read-Only Queries](#read-only-queries)
- [Scoring Model](#scoring-model)
- [Installation](#installation)
- [Deployment](#deployment)
- [Testing](#testing)
- [Security Considerations](#security-considerations)

---

## Features

- **On-chain RFQ lifecycle management** — RFQs progress through clearly defined statuses: Open, Scoring, Shortlisting, Awarded, and Cancelled.
- **Vendor registry** — Vendors self-register and are assigned a unique on-chain identifier.
- **Competitive bid submission** — Registered vendors submit bids with price, delivery timeline, and supporting notes while the RFQ is open.
- **Deadline enforcement** — Bid and evaluation deadlines are enforced at the block-height level; no submissions are accepted after the cutoff.
- **Multi-criteria weighted scoring** — Evaluators score each bid across four dimensions (price, quality, delivery, compliance) using configurable per-RFQ weights that must sum to 100.
- **Multi-evaluator support** — Multiple evaluators can independently score each bid; average weighted scores are computed on-chain.
- **Ranked shortlisting** — Managers shortlist the top bids by rank after evaluation closes.
- **Governance award** — A separate approver role finalises the contract award, providing a segregation of duties between evaluation and approval.
- **Role-based access control** — Four distinct roles (owner, manager, evaluator, approver) with explicit on-chain enforcement.
- **Full audit trail** — All state is stored in on-chain maps; every action can be independently verified.

---

## Roles

| Role | Description |
|---|---|
| **Contract Owner** | The principal that deploys the contract. Manages role assignments and can perform any manager-level action. |
| **Procurement Manager** | Creates and manages RFQs, advances lifecycle stages, assigns evaluators, shortlists bids, and rejects bids. |
| **Vendor** | Registers on the platform and submits bids on open RFQs. |
| **Evaluator** | Assigned to specific RFQs; scores bids during the Scoring phase. |
| **Approver** | Finalises the contract award from the shortlist during the Shortlisting phase. |

---

## Contract Architecture

```
SourceRank
├── Access control maps        (procurement-managers, evaluators, approvers)
├── Vendor registry            (vendor-by-id, vendor-by-principal)
├── RFQ storage                (rfqs)
├── Bid storage                (bids, bid-by-rfq-vendor, rfq-bid-count, rfq-bid-at-index)
├── Evaluator score storage    (evaluator-scores)
├── Shortlist storage          (shortlist, shortlist-size-map, bid-shortlisted)
└── RFQ evaluator assignments  (rfq-evaluator-count, rfq-evaluator-at-index, rfq-evaluator-assigned)
```

### Key Constants

| Constant | Value | Description |
|---|---|---|
| `MAX-SCORE` | 100 | Maximum score per dimension |
| `MIN-EVALUATORS` | 1 | Minimum evaluators required per RFQ |
| `MAX-SHORTLIST` | 10 | Maximum number of bids that can be shortlisted per RFQ |

---

## Error Codes

### Access Errors (1xx)

| Code | Constant | Description |
|---|---|---|
| u100 | `ERR-NOT-OWNER` | Caller is not the contract owner |
| u101 | `ERR-NOT-MANAGER` | Caller is not a procurement manager |
| u102 | `ERR-NOT-EVALUATOR` | Caller is not an evaluator or is not assigned to this RFQ |
| u103 | `ERR-NOT-APPROVER` | Caller is not a governance approver |
| u104 | `ERR-NOT-VENDOR` | Caller is not a registered active vendor |

### RFQ Errors (2xx)

| Code | Constant | Description |
|---|---|---|
| u200 | `ERR-RFQ-NOT-FOUND` | No RFQ exists with the given ID |
| u201 | `ERR-RFQ-NOT-OPEN` | RFQ is not in Open status |
| u202 | `ERR-RFQ-NOT-SCORING` | RFQ is not in Scoring status |
| u203 | `ERR-RFQ-NOT-SHORTLISTING` | RFQ is not in Shortlisting status |
| u204 | `ERR-RFQ-NOT-AWARDED` | RFQ has not been awarded |
| u205 | `ERR-RFQ-EXPIRED` | RFQ deadline has passed |

### Bid Errors (3xx)

| Code | Constant | Description |
|---|---|---|
| u300 | `ERR-BID-NOT-FOUND` | No bid exists with the given ID |
| u301 | `ERR-BID-EXISTS` | Vendor has already submitted a bid on this RFQ |
| u302 | `ERR-BID-NOT-ACTIVE` | Bid is not in Active status |
| u303 | `ERR-BID-NOT-SHORTLISTED` | Bid has not been shortlisted |

### Scoring Errors (4xx)

| Code | Constant | Description |
|---|---|---|
| u400 | `ERR-SCORE-INVALID` | One or more scores are outside the valid range [1, 100] |
| u401 | `ERR-ALREADY-SCORED` | Evaluator has already scored this bid |

### Vendor Errors (5xx)

| Code | Constant | Description |
|---|---|---|
| u500 | `ERR-ALREADY-REGISTERED` | Principal is already registered as a vendor |
| u501 | `ERR-VENDOR-NOT-FOUND` | No vendor record found for this principal or ID |

### General Errors (6xx)

| Code | Constant | Description |
|---|---|---|
| u600 | `ERR-INVALID-PARAM` | One or more parameters failed validation |
| u601 | `ERR-DEADLINE-PASSED` | The relevant deadline has already passed |
| u602 | `ERR-DEADLINE-NOT-PASSED` | The relevant deadline has not yet been reached |
| u603 | `ERR-UNAUTHORIZED` | Caller is not authorised to perform this action |

---

## RFQ Lifecycle

```
OPEN  -->  SCORING  -->  SHORTLISTING  -->  AWARDED
  |            |
  +------------+--> CANCELLED
```

| Status | Value | Description |
|---|---|---|
| Open | u1 | Accepting vendor bids until `bid-deadline` |
| Scoring | u2 | Evaluators score bids until `eval-deadline` |
| Shortlisting | u3 | Manager ranks top bids; approver selects award winner |
| Awarded | u4 | Contract awarded to a shortlisted bid |
| Cancelled | u5 | RFQ cancelled; no award will be made |

Transitions are time-gated by Stacks block height:

- `OPEN -> SCORING`: triggered by the manager after `bid-deadline` has passed.
- `SCORING -> SHORTLISTING`: triggered by the manager after `eval-deadline` has passed.
- `SHORTLISTING -> AWARDED`: triggered by a governance approver.
- `OPEN or SCORING -> CANCELLED`: triggered by the manager or owner at any time.

---

## Contract Functions

### Owner: Access Control

#### `add-manager`

```clarity
(add-manager (addr principal)) -> (response bool uint)
```

Grants procurement manager privileges to `addr`. Only callable by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `addr` | `principal` | The address to grant manager role |

---

#### `remove-manager`

```clarity
(remove-manager (addr principal)) -> (response bool uint)
```

Revokes procurement manager privileges from `addr`. Only callable by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `addr` | `principal` | The address to revoke manager role from |

---

#### `add-evaluator`

```clarity
(add-evaluator (addr principal)) -> (response bool uint)
```

Grants evaluator privileges to `addr`. Only callable by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `addr` | `principal` | The address to grant evaluator role |

---

#### `remove-evaluator`

```clarity
(remove-evaluator (addr principal)) -> (response bool uint)
```

Revokes evaluator privileges from `addr`. Only callable by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `addr` | `principal` | The address to revoke evaluator role from |

---

#### `add-approver`

```clarity
(add-approver (addr principal)) -> (response bool uint)
```

Grants governance approver privileges to `addr`. Only callable by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `addr` | `principal` | The address to grant approver role |

---

#### `remove-approver`

```clarity
(remove-approver (addr principal)) -> (response bool uint)
```

Revokes governance approver privileges from `addr`. Only callable by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `addr` | `principal` | The address to revoke approver role from |

---

### Vendor Registration

#### `register-vendor`

```clarity
(register-vendor (name (string-ascii 80)) (category (string-ascii 40))) -> (response uint uint)
```

Registers the calling principal as a vendor. Each principal may register only once. Returns the new vendor ID on success.

| Parameter | Type | Description |
|---|---|---|
| `name` | `(string-ascii 80)` | Human-readable vendor name (must be non-empty) |
| `category` | `(string-ascii 40)` | Vendor category or industry classification |

---

#### `deactivate-vendor`

```clarity
(deactivate-vendor) -> (response bool uint)
```

Marks the calling principal's vendor record as inactive. Inactive vendors cannot submit new bids. No parameters required.

---

### Manager: RFQ Management

#### `create-rfq`

```clarity
(create-rfq
  (title          (string-ascii 120))
  (description    (string-ascii 500))
  (category       (string-ascii 40))
  (budget         uint)
  (bid-deadline   uint)
  (eval-deadline  uint)
  (shortlist-size uint)
  (min-evals      uint)
  (w-price        uint)
  (w-quality      uint)
  (w-delivery     uint)
  (w-compliance   uint)) -> (response uint uint)
```

Creates a new RFQ in Open status. Returns the new RFQ ID on success. Callable by the owner or any procurement manager.

| Parameter | Type | Description |
|---|---|---|
| `title` | `(string-ascii 120)` | RFQ title (must be non-empty) |
| `description` | `(string-ascii 500)` | Detailed description of the procurement requirement |
| `category` | `(string-ascii 40)` | Procurement category |
| `budget` | `uint` | Indicative budget in microSTX or any reference unit |
| `bid-deadline` | `uint` | Stacks block height after which no new bids are accepted (must be greater than current block height) |
| `eval-deadline` | `uint` | Stacks block height after which scoring closes (must be greater than `bid-deadline`) |
| `shortlist-size` | `uint` | Maximum number of bids to shortlist (1 to 10 inclusive) |
| `min-evals` | `uint` | Minimum number of evaluator scores required before a bid may be shortlisted (minimum 1) |
| `w-price` | `uint` | Weight assigned to price score |
| `w-quality` | `uint` | Weight assigned to quality score |
| `w-delivery` | `uint` | Weight assigned to delivery score |
| `w-compliance` | `uint` | Weight assigned to compliance score |

The four weight parameters must sum to exactly `100`.

---

#### `cancel-rfq`

```clarity
(cancel-rfq (rfq-id uint)) -> (response bool uint)
```

Cancels an RFQ that is in Open or Scoring status. Callable by the owner or the RFQ's creating manager.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the RFQ to cancel |

---

#### `advance-to-scoring`

```clarity
(advance-to-scoring (rfq-id uint)) -> (response bool uint)
```

Advances an RFQ from Open to Scoring status. May only be called after `bid-deadline` has passed. Callable by the owner or the RFQ's creating manager.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the RFQ to advance |

---

#### `advance-to-shortlisting`

```clarity
(advance-to-shortlisting (rfq-id uint)) -> (response bool uint)
```

Advances an RFQ from Scoring to Shortlisting status. May only be called after `eval-deadline` has passed. Callable by the owner or the RFQ's creating manager.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the RFQ to advance |

---

### Manager: Evaluator Assignment

#### `assign-evaluator`

```clarity
(assign-evaluator (rfq-id uint) (evaluator-addr principal)) -> (response bool uint)
```

Assigns a globally registered evaluator to a specific RFQ while it is in Open status. Each evaluator may be assigned to the same RFQ only once. Callable by the owner or the RFQ's creating manager.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the RFQ |
| `evaluator-addr` | `principal` | Address of the evaluator to assign (must already hold the evaluator role) |

---

### Vendor: Bid Submission

#### `submit-bid`

```clarity
(submit-bid
  (rfq-id        uint)
  (price         uint)
  (delivery-days uint)
  (notes         (string-ascii 300))) -> (response uint uint)
```

Submits a bid on behalf of the calling vendor principal for the specified RFQ. The RFQ must be in Open status and the bid deadline must not have passed. Each vendor may submit only one bid per RFQ. Returns the new bid ID on success.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the target RFQ |
| `price` | `uint` | Proposed price (must be greater than 0) |
| `delivery-days` | `uint` | Proposed delivery time in days (must be greater than 0) |
| `notes` | `(string-ascii 300)` | Optional supporting notes or technical clarifications |

---

#### `withdraw-bid`

```clarity
(withdraw-bid (bid-id uint)) -> (response bool uint)
```

Allows a vendor to withdraw their own active bid while the RFQ is still in Open status. Withdrawn bids cannot be reinstated.

| Parameter | Type | Description |
|---|---|---|
| `bid-id` | `uint` | The ID of the bid to withdraw |

---

### Evaluator: Bid Scoring

#### `score-bid`

```clarity
(score-bid
  (bid-id           uint)
  (price-score      uint)
  (quality-score    uint)
  (delivery-score   uint)
  (compliance-score uint)) -> (response uint uint)
```

Records an evaluator's scores for a bid during the Scoring phase. The evaluator must be assigned to the bid's RFQ and must not have already scored this bid. All four scores must be in the range [1, 100]. Returns the weighted total score for this evaluation on success.

The weighted total is computed as:

```
weighted-total = (price-score * w-price) + (quality-score * w-quality)
               + (delivery-score * w-delivery) + (compliance-score * w-compliance)
```

This yields a value in the range [100, 10000].

| Parameter | Type | Description |
|---|---|---|
| `bid-id` | `uint` | The ID of the bid to score |
| `price-score` | `uint` | Price competitiveness score (1-100) |
| `quality-score` | `uint` | Quality or technical capability score (1-100) |
| `delivery-score` | `uint` | Delivery timeline score (1-100) |
| `compliance-score` | `uint` | Regulatory/policy compliance score (1-100) |

---

### Manager: Shortlisting and Rejection

#### `shortlist-bid`

```clarity
(shortlist-bid (rfq-id uint) (bid-id uint) (rank uint)) -> (response bool uint)
```

Adds an active, sufficiently scored bid to the RFQ shortlist at the specified rank position. The RFQ must be in Shortlisting status. The bid must have received scores from at least `min-evaluators` evaluators. Each bid may only be shortlisted once and the shortlist may not exceed the RFQ's configured `shortlist-size`. Callable by the owner or the RFQ's creating manager.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the RFQ |
| `bid-id` | `uint` | The ID of the bid to shortlist |
| `rank` | `uint` | 1-based rank position within the shortlist (must be within `shortlist-size`) |

---

#### `reject-bid`

```clarity
(reject-bid (rfq-id uint) (bid-id uint)) -> (response bool uint)
```

Marks an active bid as rejected. May be called during the Scoring or Shortlisting phase. Callable by the owner or the RFQ's creating manager.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the RFQ |
| `bid-id` | `uint` | The ID of the bid to reject |

---

### Approver: Contract Award

#### `award-contract`

```clarity
(award-contract (rfq-id uint) (bid-id uint)) -> (response bool uint)
```

Awards the procurement contract to a shortlisted bid. The RFQ must be in Shortlisting status and the bid must be in Shortlisted status. Updates both the bid and RFQ records to reflect the award. Callable by the owner or any governance approver.

| Parameter | Type | Description |
|---|---|---|
| `rfq-id` | `uint` | The ID of the RFQ |
| `bid-id` | `uint` | The ID of the shortlisted bid to award |

---

### Read-Only Queries

#### `get-rfq`

```clarity
(get-rfq (rfq-id uint)) -> (optional {...})
```

Returns the full RFQ record for the given ID, or `none` if not found.

---

#### `get-bid`

```clarity
(get-bid (bid-id uint)) -> (optional {...})
```

Returns the full bid record for the given ID, or `none` if not found.

---

#### `get-vendor-by-principal`

```clarity
(get-vendor-by-principal (addr principal)) -> (optional {...})
```

Returns the vendor record associated with the given principal, or `none` if not registered.

---

#### `get-vendor-by-id`

```clarity
(get-vendor-by-id (vid uint)) -> (optional {...})
```

Returns the vendor record for the given numeric vendor ID, or `none` if not found.

---

#### `get-evaluator-score`

```clarity
(get-evaluator-score (bid-id uint) (evaluator principal)) -> (optional {...})
```

Returns the score record submitted by a specific evaluator for a specific bid, or `none` if no score has been recorded.

---

#### `get-rfq-bid-count`

```clarity
(get-rfq-bid-count (rfq-id uint)) -> uint
```

Returns the total number of bids submitted for the given RFQ.

---

#### `get-rfq-bid-at-index`

```clarity
(get-rfq-bid-at-index (rfq-id uint) (index uint)) -> (optional uint)
```

Returns the bid ID at the given zero-based index for the RFQ, or `none` if the index is out of range.

---

#### `get-shortlist-entry`

```clarity
(get-shortlist-entry (rfq-id uint) (rank uint)) -> (optional uint)
```

Returns the bid ID at the given 1-based rank position on the RFQ shortlist, or `none` if no entry exists at that rank.

---

#### `get-shortlist-size`

```clarity
(get-shortlist-size (rfq-id uint)) -> uint
```

Returns the current number of bids on the shortlist for the given RFQ.

---

#### `is-bid-shortlisted`

```clarity
(is-bid-shortlisted (rfq-id uint) (bid-id uint)) -> bool
```

Returns `true` if the specified bid has been shortlisted on the given RFQ, `false` otherwise.

---

#### `get-rfq-evaluator-count`

```clarity
(get-rfq-evaluator-count (rfq-id uint)) -> uint
```

Returns the number of evaluators assigned to the given RFQ.

---

#### `get-rfq-evaluator-at-index`

```clarity
(get-rfq-evaluator-at-index (rfq-id uint) (index uint)) -> (optional principal)
```

Returns the evaluator principal at the given zero-based index for the RFQ, or `none` if the index is out of range.

---

#### `is-rfq-evaluator`

```clarity
(is-rfq-evaluator (rfq-id uint) (evaluator principal)) -> bool
```

Returns `true` if the given principal is assigned as an evaluator on the specified RFQ.

---

#### `get-average-score`

```clarity
(get-average-score (bid-id uint)) -> uint
```

Returns the average weighted score for a bid across all evaluators that have scored it. The result is on a scale of 100 to 10000. Returns `u0` if the bid has not been scored.

---

#### `get-vendor-bid-for-rfq`

```clarity
(get-vendor-bid-for-rfq (rfq-id uint) (vendor-principal principal)) -> (optional uint)
```

Returns the bid ID submitted by the given vendor principal on the specified RFQ, or `none` if no bid exists.

---

#### `get-nonces`

```clarity
(get-nonces) -> { rfq-nonce: uint, bid-nonce: uint, vendor-nonce: uint }
```

Returns the current ID counters for RFQs, bids, and vendors. Useful for determining the total number of each entity created.

---

#### `get-roles`

```clarity
(get-roles (addr principal)) -> { is-owner: bool, is-manager: bool, is-evaluator: bool, is-approver: bool }
```

Returns a map of role flags for the given address.

---

## Scoring Model

Each bid is evaluated across four dimensions by one or more assigned evaluators:

| Dimension | Description |
|---|---|
| Price | Competitiveness and value for money of the quoted price |
| Quality | Technical quality, capability, and past performance of the vendor |
| Delivery | Viability and speed of the proposed delivery timeline |
| Compliance | Adherence to regulatory, policy, or contractual requirements |

Each dimension is scored on a scale of 1 to 100. The RFQ manager configures four corresponding weights (`w-price`, `w-quality`, `w-delivery`, `w-compliance`) that must sum to exactly 100.

The weighted total for a single evaluation is:

```
weighted-total = (price-score * w-price) + (quality-score * w-quality)
               + (delivery-score * w-delivery) + (compliance-score * w-compliance)
```

The maximum possible weighted total per evaluation is 10000 (all dimensions scored 100 with all weight on that dimension). The average score across all evaluators is computed by `get-average-score`.

**Example:** For an RFQ with weights `w-price=40, w-quality=30, w-delivery=20, w-compliance=10` and evaluator scores `price=90, quality=80, delivery=85, compliance=95`:

```
weighted-total = (90 * 40) + (80 * 30) + (85 * 20) + (95 * 10)
              = 3600 + 2400 + 1700 + 950
              = 8650
```

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for running test suites)
- [Stacks CLI](https://docs.hiro.so/stacks-cli) (optional, for mainnet/testnet deployment)

### Install Clarinet

**macOS (Homebrew):**

```bash
brew install clarinet
```

**Linux / Windows (via cargo):**

```bash
cargo install clarinet
```

**Verify installation:**

```bash
clarinet --version
```

### Clone the Repository

```bash
git clone https://github.com/your-org/sourcerank.git
cd sourcerank
```

### Project Structure

```
sourcerank/
├── Clarinet.toml
├── contracts/
│   └── source-rank.clar
├── tests/
│   └── source-rank_test.ts
└── settings/
    ├── Devnet.toml
    ├── Testnet.toml
    └── Mainnet.toml
```

### Initialize a New Clarinet Project (if starting from scratch)

```bash
clarinet new sourcerank
cd sourcerank
clarinet contract new source-rank
```

Copy the contract source into `contracts/source-rank.clar`.

---

## Deployment

### Local Devnet

Start a local Stacks devnet environment with a simulated blockchain:

```bash
clarinet integrate
```

This launches a local Stacks node, Bitcoin node, and API explorer. The contract is deployed automatically to the address defined in `Clarinet.toml`.

### Testnet Deployment

1. Configure your deployer account in `settings/Testnet.toml` with a funded testnet STX address.
2. Obtain testnet STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).
3. Deploy using the Stacks CLI:

```bash
stx deploy_contract contracts/source-rank.clar source-rank \
  --testnet \
  --privateKey <YOUR_PRIVATE_KEY>
```

Or use Clarinet's built-in deployment plans:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

### Mainnet Deployment

1. Configure your deployer account in `settings/Mainnet.toml`.
2. Ensure your deployer address holds sufficient STX for deployment fees.
3. Generate and review the deployment plan:

```bash
clarinet deployments generate --mainnet
```

4. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

### Post-Deployment Configuration

After deploying, the contract owner must configure roles before the system can be used:

```bash
# Grant manager role
stx call source-rank add-manager <MANAGER_ADDRESS> --privateKey <OWNER_KEY>

# Grant evaluator role
stx call source-rank add-evaluator <EVALUATOR_ADDRESS> --privateKey <OWNER_KEY>

# Grant approver role
stx call source-rank add-approver <APPROVER_ADDRESS> --privateKey <OWNER_KEY>
```

---

## Testing

SourceRank tests are written in TypeScript using the Clarinet testing framework.

### Run All Tests

```bash
clarinet test
```

### Run a Specific Test File

```bash
clarinet test tests/source-rank_test.ts
```

### Check Contract Syntax

```bash
clarinet check
```

### Launch Interactive Console

```bash
clarinet console
```

Within the console you can call contract functions directly:

```clarity
(contract-call? .source-rank register-vendor "Acme Supplies" "Electronics")
(contract-call? .source-rank get-nonces)
```

---

## Security Considerations

- **Role separation:** The contract enforces strict separation between procurement managers (who create and evaluate RFQs), evaluators (who score bids), and approvers (who award contracts). No single role can complete the full lifecycle unilaterally.
- **One bid per vendor per RFQ:** The `bid-by-rfq-vendor` map enforces that a vendor cannot submit multiple bids for the same RFQ.
- **One score per evaluator per bid:** The `evaluator-scores` map prevents evaluators from overwriting or submitting multiple scores for the same bid.
- **Weight integrity:** RFQ weights are validated at creation time to sum to exactly 100, ensuring the scoring formula is always normalised.
- **Block-height deadlines:** All time constraints are enforced using Stacks block height, which cannot be manipulated by any participant.
- **Immutable award:** Once a contract is awarded (`RFQ-STATUS-AWARDED`), no further state changes to that RFQ are permitted by the contract logic.
- **Evaluator assignment scope:** Evaluators must be globally registered by the owner and then explicitly assigned to each RFQ by its manager, preventing unauthorised participants from scoring bids.
- **Shortlist capacity:** The shortlist is capped at `MAX-SHORTLIST` (10) entries and further constrained by the per-RFQ `shortlist-size` configured at creation time.