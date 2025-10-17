;; Drug Authenticity Verifier Contract
;; Verify pharmaceutical authenticity and prevent counterfeit medications
;; Track drug origins, monitor supply chain integrity, ensure regulatory compliance, and protect patient safety

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-DRUG-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-REGISTERED (err u102))
(define-constant ERR-INVALID-MANUFACTURER (err u103))
(define-constant ERR-COUNTERFEIT-REPORTED (err u104))
(define-constant ERR-INVALID-BATCH (err u105))

;; Data Variables
(define-data-var drug-id-counter uint u0)
(define-data-var manufacturer-counter uint u0)

;; Data Maps
(define-map drugs
  { drug-id: uint }
  {
    name: (string-ascii 100),
    manufacturer-id: uint,
    batch-number: (string-ascii 50),
    manufacture-date: uint,
    expiry-date: uint,
    ndc-number: (string-ascii 20),
    lot-number: (string-ascii 30),
    is-authentic: bool,
    is-recalled: bool,
    regulatory-approval: bool,
    registration-block: uint,
    registrar: principal
  }
)

(define-map manufacturers
  { manufacturer-id: uint }
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    address: (string-ascii 200),
    is-verified: bool,
    registration-date: uint,
    registrar: principal
  }
)

(define-map supply-chain-tracking
  { drug-id: uint, step: uint }
  {
    location: (string-ascii 100),
    timestamp: uint,
    handler: principal,
    status: (string-ascii 50),
    temperature-compliant: bool,
    verified: bool
  }
)

(define-map counterfeit-reports
  { report-id: uint }
  {
    drug-id: uint,
    reporter: principal,
    report-date: uint,
    description: (string-ascii 500),
    verified: bool,
    investigation-status: (string-ascii 50)
  }
)

(define-map authorized-verifiers
  { verifier: principal }
  { is-authorized: bool }
)

;; Private Functions
(define-private (is-authorized-verifier (verifier principal))
  (default-to false (get is-authorized (map-get? authorized-verifiers { verifier: verifier })))
)

(define-private (increment-drug-id)
  (let ((current-id (var-get drug-id-counter)))
    (var-set drug-id-counter (+ current-id u1))
    current-id
  )
)

(define-private (increment-manufacturer-id)
  (let ((current-id (var-get manufacturer-counter)))
    (var-set manufacturer-counter (+ current-id u1))
    current-id
  )
)

(define-private (validate-manufacturer (manufacturer-id uint))
  (match (map-get? manufacturers { manufacturer-id: manufacturer-id })
    manufacturer-info (get is-verified manufacturer-info)
    false
  )
)

;; Public Functions

;; Register a new pharmaceutical manufacturer
(define-public (register-manufacturer 
    (name (string-ascii 100))
    (license-number (string-ascii 50))
    (address (string-ascii 200))
  )
  (let ((new-id (increment-manufacturer-id)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set manufacturers
      { manufacturer-id: new-id }
      {
        name: name,
        license-number: license-number,
        address: address,
        is-verified: true,
        registration-date: stacks-block-height,
        registrar: tx-sender
      }
    )
    (ok new-id)
  )
)

;; Register a new pharmaceutical product
(define-public (register-pharmaceutical
    (name (string-ascii 100))
    (manufacturer-id uint)
    (batch-number (string-ascii 50))
    (manufacture-date uint)
    (expiry-date uint)
    (ndc-number (string-ascii 20))
    (lot-number (string-ascii 30))
  )
  (let ((new-drug-id (increment-drug-id)))
    (asserts! (validate-manufacturer manufacturer-id) ERR-INVALID-MANUFACTURER)
    (asserts! (is-none (map-get? drugs { drug-id: new-drug-id })) ERR-ALREADY-REGISTERED)
    (map-set drugs
      { drug-id: new-drug-id }
      {
        name: name,
        manufacturer-id: manufacturer-id,
        batch-number: batch-number,
        manufacture-date: manufacture-date,
        expiry-date: expiry-date,
        ndc-number: ndc-number,
        lot-number: lot-number,
        is-authentic: true,
        is-recalled: false,
        regulatory-approval: true,
        registration-block: stacks-block-height,
        registrar: tx-sender
      }
    )
    (ok new-drug-id)
  )
)

;; Verify pharmaceutical authenticity
(define-public (verify-authenticity (drug-id uint))
  (match (map-get? drugs { drug-id: drug-id })
    drug-info
    (let (
      (is-authentic (get is-authentic drug-info))
      (is-recalled (get is-recalled drug-info))
      (has-approval (get regulatory-approval drug-info))
      (not-expired (> (get expiry-date drug-info) stacks-block-height))
    )
      (ok {
        drug-id: drug-id,
        is-authentic: (and is-authentic (not is-recalled) has-approval not-expired),
        manufacturer-verified: (validate-manufacturer (get manufacturer-id drug-info)),
        regulatory-status: has-approval,
        recall-status: is-recalled,
        expiry-valid: not-expired
      })
    )
    ERR-DRUG-NOT-FOUND
  )
)

;; Track pharmaceutical through supply chain
(define-public (track-supply-chain
    (drug-id uint)
    (step uint)
    (location (string-ascii 100))
    (status (string-ascii 50))
    (temperature-compliant bool)
  )
  (begin
    (asserts! (is-some (map-get? drugs { drug-id: drug-id })) ERR-DRUG-NOT-FOUND)
    (map-set supply-chain-tracking
      { drug-id: drug-id, step: step }
      {
        location: location,
        timestamp: stacks-block-height,
        handler: tx-sender,
        status: status,
        temperature-compliant: temperature-compliant,
        verified: true
      }
    )
    (ok true)
  )
)

;; Report suspected counterfeit medication
(define-public (report-counterfeit
    (drug-id uint)
    (description (string-ascii 500))
  )
  (let ((report-id (+ (var-get drug-id-counter) stacks-block-height)))
    (asserts! (is-some (map-get? drugs { drug-id: drug-id })) ERR-DRUG-NOT-FOUND)
    (map-set counterfeit-reports
      { report-id: report-id }
      {
        drug-id: drug-id,
        reporter: tx-sender,
        report-date: stacks-block-height,
        description: description,
        verified: false,
        investigation-status: "pending"
      }
    )
    ;; Mark drug as potentially counterfeit pending investigation
    (match (map-get? drugs { drug-id: drug-id })
      drug-info
      (map-set drugs
        { drug-id: drug-id }
        (merge drug-info { is-authentic: false })
      )
      false
    )
    (ok report-id)
  )
)

;; Authorize verifier (only contract owner)
(define-public (authorize-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-verifiers
      { verifier: verifier }
      { is-authorized: true }
    )
    (ok true)
  )
)

;; Read-only functions

;; Get pharmaceutical information
(define-read-only (get-drug-info (drug-id uint))
  (map-get? drugs { drug-id: drug-id })
)

;; Get manufacturer information
(define-read-only (get-manufacturer-info (manufacturer-id uint))
  (map-get? manufacturers { manufacturer-id: manufacturer-id })
)

;; Get supply chain tracking information
(define-read-only (get-supply-chain-step (drug-id uint) (step uint))
  (map-get? supply-chain-tracking { drug-id: drug-id, step: step })
)

;; Get counterfeit report information
(define-read-only (get-counterfeit-report (report-id uint))
  (map-get? counterfeit-reports { report-id: report-id })
)

;; Get current drug ID counter
(define-read-only (get-drug-counter)
  (var-get drug-id-counter)
)

;; Get current manufacturer counter
(define-read-only (get-manufacturer-counter)
  (var-get manufacturer-counter)
)
