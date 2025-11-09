;; title: contract-template-library
;; version: 1.0.0
;; summary: Legal contract template management system
;; description: Manages legally-vetted smart contract templates with customization, signatures, and automated execution

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-signed (err u103))
(define-constant err-not-signed (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-invalid-version (err u106))

;; Contract Status
(define-constant status-draft u0)
(define-constant status-active u1)
(define-constant status-executed u2)
(define-constant status-cancelled u3)
(define-constant status-amended u4)

;; Template Types
(define-constant template-nda u1)
(define-constant template-employment u2)
(define-constant template-service u3)
(define-constant template-sales u4)

;; Data Variables
(define-data-var template-counter uint u0)
(define-data-var contract-counter uint u0)

;; Data Maps
(define-map templates
  { template-id: uint }
  {
    template-type: uint,
    creator: principal,
    name: (string-ascii 100),
    description: (string-utf8 500),
    created-at: uint,
    is-active: bool,
    version: uint
  }
)

(define-map contracts
  { contract-id: uint }
  {
    template-id: uint,
    creator: principal,
    party-a: principal,
    party-b: principal,
    status: uint,
    created-at: uint,
    executed-at: (optional uint),
    content-hash: (buff 32),
    custom-terms: (string-utf8 1000),
    oracle-required: bool
  }
)

(define-map signatures
  { contract-id: uint, signer: principal }
  {
    signed-at: uint,
    signature-hash: (buff 32),
    notarized: bool
  }
)

(define-map amendments
  { contract-id: uint, version: uint }
  {
    amended-by: principal,
    amended-at: uint,
    amendment-hash: (buff 32),
    approved-by-a: bool,
    approved-by-b: bool
  }
)

(define-map approvals
  { contract-id: uint, approver: principal }
  {
    approved: bool,
    approved-at: uint
  }
)

;; Public Functions

;; Create a new contract template
(define-public (create-template (template-type uint) (name (string-ascii 100)) (description (string-utf8 500)))
  (let
    (
      (new-template-id (+ (var-get template-counter) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set templates
      { template-id: new-template-id }
      {
        template-type: template-type,
        creator: tx-sender,
        name: name,
        description: description,
        created-at: stacks-block-height,
        is-active: true,
        version: u1
      }
    )
    (var-set template-counter new-template-id)
    (ok new-template-id)
  )
)

;; Create a contract from template
(define-public (create-contract (template-id uint) (party-b principal) (custom-terms (string-utf8 1000)) (content-hash (buff 32)) (oracle-required bool))
  (let
    (
      (new-contract-id (+ (var-get contract-counter) u1))
      (template (unwrap! (map-get? templates { template-id: template-id }) err-not-found))
    )
    (asserts! (get is-active template) err-invalid-status)
    (map-set contracts
      { contract-id: new-contract-id }
      {
        template-id: template-id,
        creator: tx-sender,
        party-a: tx-sender,
        party-b: party-b,
        status: status-draft,
        created-at: stacks-block-height,
        executed-at: none,
        content-hash: content-hash,
        custom-terms: custom-terms,
        oracle-required: oracle-required
      }
    )
    (var-set contract-counter new-contract-id)
    (ok new-contract-id)
  )
)

;; Sign a contract
(define-public (sign-contract (contract-id uint) (signature-hash (buff 32)))
  (let
    (
      (contract (unwrap! (map-get? contracts { contract-id: contract-id }) err-not-found))
      (existing-signature (map-get? signatures { contract-id: contract-id, signer: tx-sender }))
    )
    (asserts! (or (is-eq tx-sender (get party-a contract)) (is-eq tx-sender (get party-b contract))) err-unauthorized)
    (asserts! (is-none existing-signature) err-already-signed)
    (map-set signatures
      { contract-id: contract-id, signer: tx-sender }
      {
        signed-at: stacks-block-height,
        signature-hash: signature-hash,
        notarized: false
      }
    )
    (ok true)
  )
)

;; Notarize a signature
(define-public (notarize-signature (contract-id uint) (signer principal))
  (let
    (
      (signature (unwrap! (map-get? signatures { contract-id: contract-id, signer: signer }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set signatures
      { contract-id: contract-id, signer: signer }
      (merge signature { notarized: true })
    )
    (ok true)
  )
)

;; Execute contract when all conditions met
(define-public (execute-contract (contract-id uint))
  (let
    (
      (contract (unwrap! (map-get? contracts { contract-id: contract-id }) err-not-found))
      (sig-a (map-get? signatures { contract-id: contract-id, signer: (get party-a contract) }))
      (sig-b (map-get? signatures { contract-id: contract-id, signer: (get party-b contract) }))
    )
    (asserts! (is-some sig-a) err-not-signed)
    (asserts! (is-some sig-b) err-not-signed)
    (asserts! (is-eq (get status contract) status-active) err-invalid-status)
    (map-set contracts
      { contract-id: contract-id }
      (merge contract { status: status-executed, executed-at: (some stacks-block-height) })
    )
    (ok true)
  )
)

;; Activate contract after all signatures
(define-public (activate-contract (contract-id uint))
  (let
    (
      (contract (unwrap! (map-get? contracts { contract-id: contract-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator contract)) err-unauthorized)
    (asserts! (is-eq (get status contract) status-draft) err-invalid-status)
    (map-set contracts
      { contract-id: contract-id }
      (merge contract { status: status-active })
    )
    (ok true)
  )
)

;; Propose an amendment
(define-public (propose-amendment (contract-id uint) (version uint) (amendment-hash (buff 32)))
  (let
    (
      (contract (unwrap! (map-get? contracts { contract-id: contract-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get party-a contract)) (is-eq tx-sender (get party-b contract))) err-unauthorized)
    (map-set amendments
      { contract-id: contract-id, version: version }
      {
        amended-by: tx-sender,
        amended-at: stacks-block-height,
        amendment-hash: amendment-hash,
        approved-by-a: (is-eq tx-sender (get party-a contract)),
        approved-by-b: (is-eq tx-sender (get party-b contract))
      }
    )
    (ok true)
  )
)

;; Approve an amendment
(define-public (approve-amendment (contract-id uint) (version uint))
  (let
    (
      (contract (unwrap! (map-get? contracts { contract-id: contract-id }) err-not-found))
      (amendment (unwrap! (map-get? amendments { contract-id: contract-id, version: version }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get party-a contract)) (is-eq tx-sender (get party-b contract))) err-unauthorized)
    (if (is-eq tx-sender (get party-a contract))
      (map-set amendments
        { contract-id: contract-id, version: version }
        (merge amendment { approved-by-a: true })
      )
      (map-set amendments
        { contract-id: contract-id, version: version }
        (merge amendment { approved-by-b: true })
      )
    )
    (ok true)
  )
)

;; Cancel contract
(define-public (cancel-contract (contract-id uint))
  (let
    (
      (contract (unwrap! (map-get? contracts { contract-id: contract-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator contract)) err-unauthorized)
    (map-set contracts
      { contract-id: contract-id }
      (merge contract { status: status-cancelled })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-template (template-id uint))
  (ok (map-get? templates { template-id: template-id }))
)

(define-read-only (get-contract (contract-id uint))
  (ok (map-get? contracts { contract-id: contract-id }))
)

(define-read-only (get-signature (contract-id uint) (signer principal))
  (ok (map-get? signatures { contract-id: contract-id, signer: signer }))
)

(define-read-only (get-amendment (contract-id uint) (version uint))
  (ok (map-get? amendments { contract-id: contract-id, version: version }))
)

(define-read-only (is-fully-signed (contract-id uint))
  (let
    (
      (contract (unwrap! (map-get? contracts { contract-id: contract-id }) err-not-found))
    )
    (ok (and
      (is-some (map-get? signatures { contract-id: contract-id, signer: (get party-a contract) }))
      (is-some (map-get? signatures { contract-id: contract-id, signer: (get party-b contract) }))
    ))
  )
)

(define-read-only (get-template-count)
  (ok (var-get template-counter))
)

(define-read-only (get-contract-count)
  (ok (var-get contract-counter))
)

