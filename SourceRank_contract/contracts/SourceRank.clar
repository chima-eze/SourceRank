;; SourceRank
;; Supplier and vendor selection with on-chain bid scoring, shortlisting, and award governance.
;;
;; Roles:
;;   - Contract owner: deploys and manages global settings
;;   - Procurement managers: create and manage RFQs (Request for Quotations)
;;   - Vendors: submit bids on open RFQs
;;   - Evaluators: score bids within an RFQ
;;   - Governance approvers: finalize awards

;; ---------------------------------------------------------------------------
;; Constants
;; ---------------------------------------------------------------------------

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER             (err u100))
(define-constant ERR-NOT-MANAGER          (err u101))
(define-constant ERR-NOT-EVALUATOR        (err u102))
(define-constant ERR-NOT-APPROVER         (err u103))
(define-constant ERR-NOT-VENDOR           (err u104))
(define-constant ERR-RFQ-NOT-FOUND        (err u200))
(define-constant ERR-RFQ-NOT-OPEN         (err u201))
(define-constant ERR-RFQ-NOT-SCORING      (err u202))
(define-constant ERR-RFQ-NOT-SHORTLISTING (err u203))
(define-constant ERR-RFQ-NOT-AWARDED      (err u204))
(define-constant ERR-RFQ-EXPIRED          (err u205))
(define-constant ERR-BID-NOT-FOUND        (err u300))
(define-constant ERR-BID-EXISTS           (err u301))
(define-constant ERR-BID-NOT-ACTIVE       (err u302))
(define-constant ERR-BID-NOT-SHORTLISTED  (err u303))
(define-constant ERR-SCORE-INVALID        (err u400))
(define-constant ERR-ALREADY-SCORED       (err u401))
(define-constant ERR-ALREADY-REGISTERED   (err u500))
(define-constant ERR-VENDOR-NOT-FOUND     (err u501))
(define-constant ERR-INVALID-PARAM        (err u600))
(define-constant ERR-DEADLINE-PASSED      (err u601))
(define-constant ERR-DEADLINE-NOT-PASSED  (err u602))
(define-constant ERR-UNAUTHORIZED         (err u603))

;; RFQ status values
(define-constant RFQ-STATUS-OPEN         u1)  ;; accepting bids
(define-constant RFQ-STATUS-SCORING      u2)  ;; bids under evaluation
(define-constant RFQ-STATUS-SHORTLISTING u3)  ;; shortlist being determined
(define-constant RFQ-STATUS-AWARDED      u4)  ;; contract awarded
(define-constant RFQ-STATUS-CANCELLED    u5)  ;; cancelled

;; Bid status values
(define-constant BID-STATUS-ACTIVE       u1)
(define-constant BID-STATUS-SHORTLISTED  u2)
(define-constant BID-STATUS-AWARDED      u3)
(define-constant BID-STATUS-REJECTED     u4)
(define-constant BID-STATUS-WITHDRAWN    u5)

;; Scoring constraints
(define-constant MAX-SCORE       u100)
(define-constant MIN-EVALUATORS  u1)
(define-constant MAX-SHORTLIST   u10)

;; ---------------------------------------------------------------------------
;; Data vars
;; ---------------------------------------------------------------------------

(define-data-var rfq-nonce      uint u0)
(define-data-var bid-nonce      uint u0)
(define-data-var vendor-nonce   uint u0)

;; ---------------------------------------------------------------------------
;; Access control maps
;; ---------------------------------------------------------------------------

(define-map procurement-managers principal bool)
(define-map evaluators            principal bool)
(define-map approvers             principal bool)

;; ---------------------------------------------------------------------------
;; Vendor registry
;; ---------------------------------------------------------------------------

(define-map vendor-by-id
  { vendor-id: uint }
  {
    owner:      principal,
    name:       (string-ascii 80),
    category:   (string-ascii 40),
    registered: uint,
    active:     bool
  }
)

(define-map vendor-by-principal
  principal
  uint
)

;; ---------------------------------------------------------------------------
;; RFQ (Request for Quotation)
;; ---------------------------------------------------------------------------

(define-map rfqs
  { rfq-id: uint }
  {
    manager:           principal,
    title:             (string-ascii 120),
    description:       (string-ascii 500),
    category:          (string-ascii 40),
    budget:            uint,
    bid-deadline:      uint,
    eval-deadline:     uint,
    status:            uint,
    shortlist-size:    uint,
    min-evaluators:    uint,
    created-at:        uint,
    awarded-bid:       (optional uint),
    weight-price:      uint,
    weight-quality:    uint,
    weight-delivery:   uint,
    weight-compliance: uint
  }
)

;; ---------------------------------------------------------------------------
;; Bids
;; ---------------------------------------------------------------------------

(define-map bids
  { bid-id: uint }
  {
    rfq-id:               uint,
    vendor-id:            uint,
    vendor:               principal,
    price:                uint,
    delivery-days:        uint,
    notes:                (string-ascii 300),
    submitted-at:         uint,
    status:               uint,
    total-score:          uint,
    score-count:          uint,
    cum-price-score:      uint,
    cum-quality-score:    uint,
    cum-delivery-score:   uint,
    cum-compliance-score: uint
  }
)

(define-map bid-by-rfq-vendor
  { rfq-id: uint, vendor-id: uint }
  uint
)

(define-map rfq-bid-count
  { rfq-id: uint }
  uint
)

(define-map rfq-bid-at-index
  { rfq-id: uint, index: uint }
  uint
)

;; ---------------------------------------------------------------------------
;; Evaluator scores per bid
;; ---------------------------------------------------------------------------

(define-map evaluator-scores
  { bid-id: uint, evaluator: principal }
  {
    price-score:      uint,
    quality-score:    uint,
    delivery-score:   uint,
    compliance-score: uint,
    weighted-total:   uint,
    scored-at:        uint
  }
)

;; ---------------------------------------------------------------------------
;; Shortlist
;; ---------------------------------------------------------------------------

(define-map shortlist
  { rfq-id: uint, rank: uint }
  uint
)

(define-map shortlist-size-map
  { rfq-id: uint }
  uint
)

(define-map bid-shortlisted
  { rfq-id: uint, bid-id: uint }
  bool
)

;; ---------------------------------------------------------------------------
;; RFQ evaluator assignments
;; ---------------------------------------------------------------------------

(define-map rfq-evaluator-count
  { rfq-id: uint }
  uint
)

(define-map rfq-evaluator-at-index
  { rfq-id: uint, index: uint }
  principal
)

(define-map rfq-evaluator-assigned
  { rfq-id: uint, evaluator: principal }
  bool
)

;; ---------------------------------------------------------------------------
;; Private helpers
;; ---------------------------------------------------------------------------

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-manager)
  (default-to false (map-get? procurement-managers tx-sender))
)

(define-private (is-evaluator)
  (default-to false (map-get? evaluators tx-sender))
)

(define-private (is-approver)
  (default-to false (map-get? approvers tx-sender))
)

(define-private (compute-weighted-score
    (price-score      uint)
    (quality-score    uint)
    (delivery-score   uint)
    (compliance-score uint)
    (w-price          uint)
    (w-quality        uint)
    (w-delivery       uint)
    (w-compliance     uint))
  ;; Returns weighted total out of 10000 (score * weight, both max 100)
  (+
    (* price-score w-price)
    (* quality-score w-quality)
    (* delivery-score w-delivery)
    (* compliance-score w-compliance)
  )
)

;; ---------------------------------------------------------------------------
;; Owner: access control management
;; ---------------------------------------------------------------------------

(define-public (add-manager (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set procurement-managers addr true))
  )
)

(define-public (remove-manager (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set procurement-managers addr false))
  )
)

(define-public (add-evaluator (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set evaluators addr true))
  )
)

(define-public (remove-evaluator (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set evaluators addr false))
  )
)

(define-public (add-approver (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set approvers addr true))
  )
)

(define-public (remove-approver (addr principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (ok (map-set approvers addr false))
  )
)

;; ---------------------------------------------------------------------------
;; Vendor registration
;; ---------------------------------------------------------------------------

(define-public (register-vendor
    (name     (string-ascii 80))
    (category (string-ascii 40)))
  (let (
    (existing (map-get? vendor-by-principal tx-sender))
  )
    (asserts! (is-none existing) ERR-ALREADY-REGISTERED)
    (asserts! (> (len name) u0) ERR-INVALID-PARAM)
    (let (
      (new-id (+ (var-get vendor-nonce) u1))
    )
      (var-set vendor-nonce new-id)
      (map-set vendor-by-id { vendor-id: new-id }
        {
          owner:      tx-sender,
          name:       name,
          category:   category,
          registered: stacks-block-height,
          active:     true
        }
      )
      (map-set vendor-by-principal tx-sender new-id)
      (ok new-id)
    )
  )
)

(define-public (deactivate-vendor)
  (let (
    (vid (unwrap! (map-get? vendor-by-principal tx-sender) ERR-VENDOR-NOT-FOUND))
    (vendor-data (unwrap! (map-get? vendor-by-id { vendor-id: vid }) ERR-VENDOR-NOT-FOUND))
  )
    (map-set vendor-by-id { vendor-id: vid }
      (merge vendor-data { active: false })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Manager: create and manage RFQs
;; ---------------------------------------------------------------------------

(define-public (create-rfq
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
    (w-compliance   uint))
  (begin
    (asserts! (or (is-owner) (is-manager)) ERR-NOT-MANAGER)
    (asserts! (> (len title) u0) ERR-INVALID-PARAM)
    (asserts! (> bid-deadline stacks-block-height) ERR-INVALID-PARAM)
    (asserts! (> eval-deadline bid-deadline) ERR-INVALID-PARAM)
    (asserts! (and (> shortlist-size u0) (<= shortlist-size MAX-SHORTLIST)) ERR-INVALID-PARAM)
    (asserts! (>= min-evals MIN-EVALUATORS) ERR-INVALID-PARAM)
    ;; Weights must sum to exactly 100
    (asserts! (is-eq (+ (+ w-price w-quality) (+ w-delivery w-compliance)) u100) ERR-INVALID-PARAM)
    (let (
      (new-id (+ (var-get rfq-nonce) u1))
    )
      (var-set rfq-nonce new-id)
      (map-set rfqs { rfq-id: new-id }
        {
          manager:           tx-sender,
          title:             title,
          description:       description,
          category:          category,
          budget:            budget,
          bid-deadline:      bid-deadline,
          eval-deadline:     eval-deadline,
          status:            RFQ-STATUS-OPEN,
          shortlist-size:    shortlist-size,
          min-evaluators:    min-evals,
          created-at:        stacks-block-height,
          awarded-bid:       none,
          weight-price:      w-price,
          weight-quality:    w-quality,
          weight-delivery:   w-delivery,
          weight-compliance: w-compliance
        }
      )
      (map-set rfq-bid-count { rfq-id: new-id } u0)
      (map-set rfq-evaluator-count { rfq-id: new-id } u0)
      (ok new-id)
    )
  )
)

(define-public (cancel-rfq (rfq-id uint))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
  )
    (asserts! (or (is-owner) (is-eq tx-sender (get manager rfq))) ERR-NOT-MANAGER)
    (asserts!
      (or
        (is-eq (get status rfq) RFQ-STATUS-OPEN)
        (is-eq (get status rfq) RFQ-STATUS-SCORING)
      )
      ERR-UNAUTHORIZED
    )
    (map-set rfqs { rfq-id: rfq-id }
      (merge rfq { status: RFQ-STATUS-CANCELLED })
    )
    (ok true)
  )
)

;; Manager advances RFQ from OPEN -> SCORING after bid deadline passes
(define-public (advance-to-scoring (rfq-id uint))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
  )
    (asserts! (or (is-owner) (is-eq tx-sender (get manager rfq))) ERR-NOT-MANAGER)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-OPEN) ERR-RFQ-NOT-OPEN)
    (asserts! (>= stacks-block-height (get bid-deadline rfq)) ERR-DEADLINE-NOT-PASSED)
    (map-set rfqs { rfq-id: rfq-id }
      (merge rfq { status: RFQ-STATUS-SCORING })
    )
    (ok true)
  )
)

;; Manager advances RFQ from SCORING -> SHORTLISTING after eval deadline passes
(define-public (advance-to-shortlisting (rfq-id uint))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
  )
    (asserts! (or (is-owner) (is-eq tx-sender (get manager rfq))) ERR-NOT-MANAGER)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-SCORING) ERR-RFQ-NOT-SCORING)
    (asserts! (>= stacks-block-height (get eval-deadline rfq)) ERR-DEADLINE-NOT-PASSED)
    (map-set rfqs { rfq-id: rfq-id }
      (merge rfq { status: RFQ-STATUS-SHORTLISTING })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Manager: assign evaluators to an RFQ
;; ---------------------------------------------------------------------------

(define-public (assign-evaluator (rfq-id uint) (evaluator-addr principal))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
    (already (default-to false (map-get? rfq-evaluator-assigned { rfq-id: rfq-id, evaluator: evaluator-addr })))
    (count (default-to u0 (map-get? rfq-evaluator-count { rfq-id: rfq-id })))
    (addr-is-eval (default-to false (map-get? evaluators evaluator-addr)))
  )
    (asserts! (or (is-owner) (is-eq tx-sender (get manager rfq))) ERR-NOT-MANAGER)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-OPEN) ERR-RFQ-NOT-OPEN)
    (asserts! addr-is-eval ERR-NOT-EVALUATOR)
    (asserts! (not already) ERR-ALREADY-REGISTERED)
    (map-set rfq-evaluator-assigned { rfq-id: rfq-id, evaluator: evaluator-addr } true)
    (map-set rfq-evaluator-at-index { rfq-id: rfq-id, index: count } evaluator-addr)
    (map-set rfq-evaluator-count { rfq-id: rfq-id } (+ count u1))
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Vendor: submit a bid
;; ---------------------------------------------------------------------------

(define-public (submit-bid
    (rfq-id        uint)
    (price         uint)
    (delivery-days uint)
    (notes         (string-ascii 300)))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
    (vid (unwrap! (map-get? vendor-by-principal tx-sender) ERR-NOT-VENDOR))
    (vendor-data (unwrap! (map-get? vendor-by-id { vendor-id: vid }) ERR-VENDOR-NOT-FOUND))
    (existing-bid (map-get? bid-by-rfq-vendor { rfq-id: rfq-id, vendor-id: vid }))
    (bid-count (default-to u0 (map-get? rfq-bid-count { rfq-id: rfq-id })))
  )
    (asserts! (get active vendor-data) ERR-NOT-VENDOR)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-OPEN) ERR-RFQ-NOT-OPEN)
    (asserts! (< stacks-block-height (get bid-deadline rfq)) ERR-DEADLINE-PASSED)
    (asserts! (is-none existing-bid) ERR-BID-EXISTS)
    (asserts! (> price u0) ERR-INVALID-PARAM)
    (asserts! (> delivery-days u0) ERR-INVALID-PARAM)
    (let (
      (new-bid-id (+ (var-get bid-nonce) u1))
    )
      (var-set bid-nonce new-bid-id)
      (map-set bids { bid-id: new-bid-id }
        {
          rfq-id:               rfq-id,
          vendor-id:            vid,
          vendor:               tx-sender,
          price:                price,
          delivery-days:        delivery-days,
          notes:                notes,
          submitted-at:         stacks-block-height,
          status:               BID-STATUS-ACTIVE,
          total-score:          u0,
          score-count:          u0,
          cum-price-score:      u0,
          cum-quality-score:    u0,
          cum-delivery-score:   u0,
          cum-compliance-score: u0
        }
      )
      (map-set bid-by-rfq-vendor { rfq-id: rfq-id, vendor-id: vid } new-bid-id)
      (map-set rfq-bid-at-index { rfq-id: rfq-id, index: bid-count } new-bid-id)
      (map-set rfq-bid-count { rfq-id: rfq-id } (+ bid-count u1))
      (ok new-bid-id)
    )
  )
)

;; Vendor withdraws their bid (only while RFQ is OPEN and before deadline)
(define-public (withdraw-bid (bid-id uint))
  (let (
    (bid (unwrap! (map-get? bids { bid-id: bid-id }) ERR-BID-NOT-FOUND))
    (rfq (unwrap! (map-get? rfqs { rfq-id: (get rfq-id bid) }) ERR-RFQ-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get vendor bid)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-OPEN) ERR-RFQ-NOT-OPEN)
    (asserts! (is-eq (get status bid) BID-STATUS-ACTIVE) ERR-BID-NOT-ACTIVE)
    (map-set bids { bid-id: bid-id }
      (merge bid { status: BID-STATUS-WITHDRAWN })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Evaluator: score a bid
;; ---------------------------------------------------------------------------

(define-public (score-bid
    (bid-id           uint)
    (price-score      uint)
    (quality-score    uint)
    (delivery-score   uint)
    (compliance-score uint))
  (let (
    (bid (unwrap! (map-get? bids { bid-id: bid-id }) ERR-BID-NOT-FOUND))
    (rfq-id (get rfq-id bid))
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
    (assigned (default-to false (map-get? rfq-evaluator-assigned { rfq-id: rfq-id, evaluator: tx-sender })))
    (already-scored (map-get? evaluator-scores { bid-id: bid-id, evaluator: tx-sender }))
  )
    (asserts! (is-evaluator) ERR-NOT-EVALUATOR)
    (asserts! assigned ERR-NOT-EVALUATOR)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-SCORING) ERR-RFQ-NOT-SCORING)
    (asserts! (< stacks-block-height (get eval-deadline rfq)) ERR-DEADLINE-PASSED)
    (asserts! (is-eq (get status bid) BID-STATUS-ACTIVE) ERR-BID-NOT-ACTIVE)
    (asserts! (is-none already-scored) ERR-ALREADY-SCORED)
    ;; Validate all scores are in [1, 100]
    (asserts! (and (>= price-score u1)      (<= price-score MAX-SCORE)) ERR-SCORE-INVALID)
    (asserts! (and (>= quality-score u1)    (<= quality-score MAX-SCORE)) ERR-SCORE-INVALID)
    (asserts! (and (>= delivery-score u1)   (<= delivery-score MAX-SCORE)) ERR-SCORE-INVALID)
    (asserts! (and (>= compliance-score u1) (<= compliance-score MAX-SCORE)) ERR-SCORE-INVALID)
    (let (
      (weighted (compute-weighted-score
        price-score quality-score delivery-score compliance-score
        (get weight-price rfq)
        (get weight-quality rfq)
        (get weight-delivery rfq)
        (get weight-compliance rfq)
      ))
    )
      (map-set evaluator-scores { bid-id: bid-id, evaluator: tx-sender }
        {
          price-score:      price-score,
          quality-score:    quality-score,
          delivery-score:   delivery-score,
          compliance-score: compliance-score,
          weighted-total:   weighted,
          scored-at:        stacks-block-height
        }
      )
      (map-set bids { bid-id: bid-id }
        (merge bid
          {
            total-score:          (+ (get total-score bid) weighted),
            score-count:          (+ (get score-count bid) u1),
            cum-price-score:      (+ (get cum-price-score bid) price-score),
            cum-quality-score:    (+ (get cum-quality-score bid) quality-score),
            cum-delivery-score:   (+ (get cum-delivery-score bid) delivery-score),
            cum-compliance-score: (+ (get cum-compliance-score bid) compliance-score)
          }
        )
      )
      (ok weighted)
    )
  )
)

;; ---------------------------------------------------------------------------
;; Manager: shortlist a bid (called once per bid to shortlist)
;; ---------------------------------------------------------------------------

(define-public (shortlist-bid (rfq-id uint) (bid-id uint) (rank uint))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
    (bid (unwrap! (map-get? bids { bid-id: bid-id }) ERR-BID-NOT-FOUND))
    (current-size (default-to u0 (map-get? shortlist-size-map { rfq-id: rfq-id })))
    (already (default-to false (map-get? bid-shortlisted { rfq-id: rfq-id, bid-id: bid-id })))
  )
    (asserts! (or (is-owner) (is-eq tx-sender (get manager rfq))) ERR-NOT-MANAGER)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-SHORTLISTING) ERR-RFQ-NOT-SHORTLISTING)
    (asserts! (is-eq (get rfq-id bid) rfq-id) ERR-INVALID-PARAM)
    (asserts! (is-eq (get status bid) BID-STATUS-ACTIVE) ERR-BID-NOT-ACTIVE)
    (asserts! (not already) ERR-BID-EXISTS)
    (asserts! (< current-size (get shortlist-size rfq)) ERR-INVALID-PARAM)
    (asserts! (>= (get score-count bid) (get min-evaluators rfq)) ERR-INVALID-PARAM)
    ;; rank is 1-based and must be within allowed shortlist size
    (asserts! (and (>= rank u1) (<= rank (get shortlist-size rfq))) ERR-INVALID-PARAM)
    (map-set shortlist { rfq-id: rfq-id, rank: rank } bid-id)
    (map-set bid-shortlisted { rfq-id: rfq-id, bid-id: bid-id } true)
    (map-set shortlist-size-map { rfq-id: rfq-id } (+ current-size u1))
    (map-set bids { bid-id: bid-id }
      (merge bid { status: BID-STATUS-SHORTLISTED })
    )
    (ok true)
  )
)

;; Manager: reject a non-shortlisted bid
(define-public (reject-bid (rfq-id uint) (bid-id uint))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
    (bid (unwrap! (map-get? bids { bid-id: bid-id }) ERR-BID-NOT-FOUND))
  )
    (asserts! (or (is-owner) (is-eq tx-sender (get manager rfq))) ERR-NOT-MANAGER)
    (asserts!
      (or
        (is-eq (get status rfq) RFQ-STATUS-SCORING)
        (is-eq (get status rfq) RFQ-STATUS-SHORTLISTING)
      )
      ERR-UNAUTHORIZED
    )
    (asserts! (is-eq (get rfq-id bid) rfq-id) ERR-INVALID-PARAM)
    (asserts! (is-eq (get status bid) BID-STATUS-ACTIVE) ERR-BID-NOT-ACTIVE)
    (map-set bids { bid-id: bid-id }
      (merge bid { status: BID-STATUS-REJECTED })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Approver: award contract to a shortlisted bid
;; ---------------------------------------------------------------------------

(define-public (award-contract (rfq-id uint) (bid-id uint))
  (let (
    (rfq (unwrap! (map-get? rfqs { rfq-id: rfq-id }) ERR-RFQ-NOT-FOUND))
    (bid (unwrap! (map-get? bids { bid-id: bid-id }) ERR-BID-NOT-FOUND))
    (sl (default-to false (map-get? bid-shortlisted { rfq-id: rfq-id, bid-id: bid-id })))
  )
    (asserts! (or (is-owner) (is-approver)) ERR-NOT-APPROVER)
    (asserts! (is-eq (get status rfq) RFQ-STATUS-SHORTLISTING) ERR-RFQ-NOT-SHORTLISTING)
    (asserts! (is-eq (get rfq-id bid) rfq-id) ERR-INVALID-PARAM)
    (asserts! (is-eq (get status bid) BID-STATUS-SHORTLISTED) ERR-BID-NOT-SHORTLISTED)
    (asserts! sl ERR-BID-NOT-SHORTLISTED)
    (map-set bids { bid-id: bid-id }
      (merge bid { status: BID-STATUS-AWARDED })
    )
    (map-set rfqs { rfq-id: rfq-id }
      (merge rfq { status: RFQ-STATUS-AWARDED, awarded-bid: (some bid-id) })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Read-only queries
;; ---------------------------------------------------------------------------

(define-read-only (get-rfq (rfq-id uint))
  (map-get? rfqs { rfq-id: rfq-id })
)

(define-read-only (get-bid (bid-id uint))
  (map-get? bids { bid-id: bid-id })
)

(define-read-only (get-vendor-by-principal (addr principal))
  (match (map-get? vendor-by-principal addr)
    vid (map-get? vendor-by-id { vendor-id: vid })
    none
  )
)

(define-read-only (get-vendor-by-id (vid uint))
  (map-get? vendor-by-id { vendor-id: vid })
)

(define-read-only (get-evaluator-score (bid-id uint) (evaluator principal))
  (map-get? evaluator-scores { bid-id: bid-id, evaluator: evaluator })
)

(define-read-only (get-rfq-bid-count (rfq-id uint))
  (default-to u0 (map-get? rfq-bid-count { rfq-id: rfq-id }))
)

(define-read-only (get-rfq-bid-at-index (rfq-id uint) (index uint))
  (map-get? rfq-bid-at-index { rfq-id: rfq-id, index: index })
)

(define-read-only (get-shortlist-entry (rfq-id uint) (rank uint))
  (map-get? shortlist { rfq-id: rfq-id, rank: rank })
)

(define-read-only (get-shortlist-size (rfq-id uint))
  (default-to u0 (map-get? shortlist-size-map { rfq-id: rfq-id }))
)

(define-read-only (is-bid-shortlisted (rfq-id uint) (bid-id uint))
  (default-to false (map-get? bid-shortlisted { rfq-id: rfq-id, bid-id: bid-id }))
)

(define-read-only (get-rfq-evaluator-count (rfq-id uint))
  (default-to u0 (map-get? rfq-evaluator-count { rfq-id: rfq-id }))
)

(define-read-only (get-rfq-evaluator-at-index (rfq-id uint) (index uint))
  (map-get? rfq-evaluator-at-index { rfq-id: rfq-id, index: index })
)

(define-read-only (is-rfq-evaluator (rfq-id uint) (evaluator principal))
  (default-to false (map-get? rfq-evaluator-assigned { rfq-id: rfq-id, evaluator: evaluator }))
)

;; Returns the average weighted score for a bid (out of 10000), or u0 if unscored
(define-read-only (get-average-score (bid-id uint))
  (match (map-get? bids { bid-id: bid-id })
    bid (if (> (get score-count bid) u0)
          (/ (get total-score bid) (get score-count bid))
          u0)
    u0
  )
)

;; Returns the bid-id of the vendor's bid on a given RFQ, if one exists
(define-read-only (get-vendor-bid-for-rfq (rfq-id uint) (vendor-principal principal))
  (match (map-get? vendor-by-principal vendor-principal)
    vid (map-get? bid-by-rfq-vendor { rfq-id: rfq-id, vendor-id: vid })
    none
  )
)

;; Returns current nonce counters
(define-read-only (get-nonces)
  {
    rfq-nonce:    (var-get rfq-nonce),
    bid-nonce:    (var-get bid-nonce),
    vendor-nonce: (var-get vendor-nonce)
  }
)

;; Returns role flags for a given address
(define-read-only (get-roles (addr principal))
  {
    is-owner:     (is-eq addr CONTRACT-OWNER),
    is-manager:   (default-to false (map-get? procurement-managers addr)),
    is-evaluator: (default-to false (map-get? evaluators addr)),
    is-approver:  (default-to false (map-get? approvers addr))
  }
)
