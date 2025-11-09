;; title: dispute-resolution-and-arbitration
;; version: 1.0.0
;; summary: Decentralized arbitration and dispute resolution system
;; description: Manages dispute resolution through qualified arbitrators with escrow, binding awards, and reputation tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-status (err u203))
(define-constant err-insufficient-funds (err u204))
(define-constant err-already-voted (err u205))
(define-constant err-dispute-closed (err u206))
(define-constant err-invalid-arbitrator (err u207))
(define-constant err-appeal-denied (err u208))

;; Dispute Status
(define-constant status-open u0)
(define-constant status-in-review u1)
(define-constant status-arbitration u2)
(define-constant status-resolved u3)
(define-constant status-appealed u4)
(define-constant status-closed u5)

;; Arbitrator Qualification Levels
(define-constant level-junior u1)
(define-constant level-senior u2)
(define-constant level-expert u3)

;; Data Variables
(define-data-var dispute-counter uint u0)
(define-data-var arbitrator-counter uint u0)
(define-data-var min-escrow-amount uint u1000000)

;; Data Maps
(define-map disputes
  { dispute-id: uint }
  {
    contract-id: uint,
    complainant: principal,
    respondent: principal,
    arbitrator: (optional principal),
    status: uint,
    created-at: uint,
    resolved-at: (optional uint),
    dispute-description: (string-utf8 1000),
    escrow-amount: uint,
    resolution: (optional (string-utf8 500)),
    appeal-count: uint,
    case-value: uint
  }
)

(define-map escrow-funds
  { dispute-id: uint }
  {
    complainant-deposit: uint,
    respondent-deposit: uint,
    total-locked: uint,
    released: bool,
    winner: (optional principal)
  }
)

(define-map arbitrators
  { arbitrator-id: uint }
  {
    address: principal,
    qualification-level: uint,
    specialization: (string-ascii 50),
    cases-completed: uint,
    cases-successful: uint,
    rating: uint,
    is-active: bool,
    joined-at: uint
  }
)

(define-map arbitrator-assignments
  { dispute-id: uint, arbitrator: principal }
  {
    assigned-at: uint,
    decision: (optional bool),
    decision-at: (optional uint),
    reasoning: (optional (string-utf8 500))
  }
)

(define-map arbitrator-votes
  { dispute-id: uint, arbitrator: principal }
  {
    vote-for-complainant: bool,
    voted-at: uint,
    vote-weight: uint
  }
)

(define-map appeals
  { dispute-id: uint, appeal-round: uint }
  {
    appealed-by: principal,
    appealed-at: uint,
    panel-size: uint,
    appeal-fee: uint,
    status: uint
  }
)

(define-map ratings
  { dispute-id: uint, rater: principal }
  {
    arbitrator: principal,
    rating-score: uint,
    rated-at: uint,
    feedback: (string-utf8 200)
  }
)

;; Public Functions

;; Register as an arbitrator
(define-public (register-arbitrator (qualification-level uint) (specialization (string-ascii 50)))
  (let
    (
      (new-arbitrator-id (+ (var-get arbitrator-counter) u1))
    )
    (map-set arbitrators
      { arbitrator-id: new-arbitrator-id }
      {
        address: tx-sender,
        qualification-level: qualification-level,
        specialization: specialization,
        cases-completed: u0,
        cases-successful: u0,
        rating: u50,
        is-active: true,
        joined-at: stacks-block-height
      }
    )
    (var-set arbitrator-counter new-arbitrator-id)
    (ok new-arbitrator-id)
  )
)

;; Create a new dispute
(define-public (create-dispute (contract-id uint) (respondent principal) (description (string-utf8 1000)) (case-value uint))
  (let
    (
      (new-dispute-id (+ (var-get dispute-counter) u1))
      (required-escrow (var-get min-escrow-amount))
    )
    (try! (stx-transfer? required-escrow tx-sender (as-contract tx-sender)))
    (map-set disputes
      { dispute-id: new-dispute-id }
      {
        contract-id: contract-id,
        complainant: tx-sender,
        respondent: respondent,
        arbitrator: none,
        status: status-open,
        created-at: stacks-block-height,
        resolved-at: none,
        dispute-description: description,
        escrow-amount: required-escrow,
        resolution: none,
        appeal-count: u0,
        case-value: case-value
      }
    )
    (map-set escrow-funds
      { dispute-id: new-dispute-id }
      {
        complainant-deposit: required-escrow,
        respondent-deposit: u0,
        total-locked: required-escrow,
        released: false,
        winner: none
      }
    )
    (var-set dispute-counter new-dispute-id)
    (ok new-dispute-id)
  )
)

;; Respondent deposits escrow
(define-public (deposit-respondent-escrow (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (escrow (unwrap! (map-get? escrow-funds { dispute-id: dispute-id }) err-not-found))
      (required-amount (var-get min-escrow-amount))
    )
    (asserts! (is-eq tx-sender (get respondent dispute)) err-unauthorized)
    (asserts! (is-eq (get status dispute) status-open) err-invalid-status)
    (try! (stx-transfer? required-amount tx-sender (as-contract tx-sender)))
    (map-set escrow-funds
      { dispute-id: dispute-id }
      (merge escrow {
        respondent-deposit: required-amount,
        total-locked: (+ (get total-locked escrow) required-amount)
      })
    )
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute { status: status-in-review })
    )
    (ok true)
  )
)

;; Assign arbitrator to dispute
(define-public (assign-arbitrator (dispute-id uint) (arbitrator principal))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
    )
    (asserts! (is-eq (get status dispute) status-in-review) err-invalid-status)
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute { arbitrator: (some arbitrator), status: status-arbitration })
    )
    (map-set arbitrator-assignments
      { dispute-id: dispute-id, arbitrator: arbitrator }
      {
        assigned-at: stacks-block-height,
        decision: none,
        decision-at: none,
        reasoning: none
      }
    )
    (ok true)
  )
)

;; Arbitrator submits decision
(define-public (submit-decision (dispute-id uint) (decision-for-complainant bool) (reasoning (string-utf8 500)))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (arbitrator (unwrap! (get arbitrator dispute) err-not-found))
    )
    (asserts! (is-eq tx-sender arbitrator) err-unauthorized)
    (asserts! (is-eq (get status dispute) status-arbitration) err-invalid-status)
    (map-set arbitrator-assignments
      { dispute-id: dispute-id, arbitrator: tx-sender }
      {
        assigned-at: stacks-block-height,
        decision: (some decision-for-complainant),
        decision-at: (some stacks-block-height),
        reasoning: (some reasoning)
      }
    )
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute {
        status: status-resolved,
        resolved-at: (some stacks-block-height),
        resolution: (some reasoning)
      })
    )
    (ok true)
  )
)

;; Execute arbitration award
(define-public (execute-award (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (escrow (unwrap! (map-get? escrow-funds { dispute-id: dispute-id }) err-not-found))
      (assignment (unwrap! (map-get? arbitrator-assignments { dispute-id: dispute-id, arbitrator: (unwrap! (get arbitrator dispute) err-not-found) }) err-not-found))
      (decision (unwrap! (get decision assignment) err-not-found))
    )
    (asserts! (is-eq (get status dispute) status-resolved) err-invalid-status)
    (asserts! (not (get released escrow)) err-dispute-closed)
    (let
      (
        (winner (if decision (get complainant dispute) (get respondent dispute)))
        (total-amount (get total-locked escrow))
      )
      (try! (as-contract (stx-transfer? total-amount tx-sender winner)))
      (map-set escrow-funds
        { dispute-id: dispute-id }
        (merge escrow { released: true, winner: (some winner) })
      )
      (ok true)
    )
  )
)

;; File an appeal
(define-public (file-appeal (dispute-id uint) (appeal-fee uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (current-appeals (get appeal-count dispute))
    )
    (asserts! (or (is-eq tx-sender (get complainant dispute)) (is-eq tx-sender (get respondent dispute))) err-unauthorized)
    (asserts! (is-eq (get status dispute) status-resolved) err-invalid-status)
    (asserts! (< current-appeals u3) err-appeal-denied)
    (try! (stx-transfer? appeal-fee tx-sender (as-contract tx-sender)))
    (map-set appeals
      { dispute-id: dispute-id, appeal-round: (+ current-appeals u1) }
      {
        appealed-by: tx-sender,
        appealed-at: stacks-block-height,
        panel-size: (+ u3 (* current-appeals u2)),
        appeal-fee: appeal-fee,
        status: status-open
      }
    )
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute {
        status: status-appealed,
        appeal-count: (+ current-appeals u1)
      })
    )
    (ok true)
  )
)

;; Rate an arbitrator
(define-public (rate-arbitrator (dispute-id uint) (arbitrator principal) (rating-score uint) (feedback (string-utf8 200)))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get complainant dispute)) (is-eq tx-sender (get respondent dispute))) err-unauthorized)
    (asserts! (>= (get status dispute) status-resolved) err-invalid-status)
    (map-set ratings
      { dispute-id: dispute-id, rater: tx-sender }
      {
        arbitrator: arbitrator,
        rating-score: rating-score,
        rated-at: stacks-block-height,
        feedback: feedback
      }
    )
    (ok true)
  )
)

;; Close dispute
(define-public (close-dispute (dispute-id uint))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (escrow (unwrap! (map-get? escrow-funds { dispute-id: dispute-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get released escrow) err-invalid-status)
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute { status: status-closed })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-dispute (dispute-id uint))
  (ok (map-get? disputes { dispute-id: dispute-id }))
)

(define-read-only (get-arbitrator (arbitrator-id uint))
  (ok (map-get? arbitrators { arbitrator-id: arbitrator-id }))
)

(define-read-only (get-escrow (dispute-id uint))
  (ok (map-get? escrow-funds { dispute-id: dispute-id }))
)

(define-read-only (get-assignment (dispute-id uint) (arbitrator principal))
  (ok (map-get? arbitrator-assignments { dispute-id: dispute-id, arbitrator: arbitrator }))
)

(define-read-only (get-appeal (dispute-id uint) (appeal-round uint))
  (ok (map-get? appeals { dispute-id: dispute-id, appeal-round: appeal-round }))
)

(define-read-only (get-rating (dispute-id uint) (rater principal))
  (ok (map-get? ratings { dispute-id: dispute-id, rater: rater }))
)

(define-read-only (get-dispute-count)
  (ok (var-get dispute-counter))
)

(define-read-only (get-arbitrator-count)
  (ok (var-get arbitrator-counter))
)

(define-read-only (get-min-escrow)
  (ok (var-get min-escrow-amount))
)

