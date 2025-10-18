;; claims-settlement-coordinator
;; Processes insurance claims and damage reports, coordinates with adjusters,
;; manages settlement calculations and payments, ensures compliance with policy terms

;; constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-CLAIM-NOT-FOUND (err u201))
(define-constant ERR-POLICY-NOT-FOUND (err u202))
(define-constant ERR-INVALID-CLAIM-AMOUNT (err u203))
(define-constant ERR-CLAIM-ALREADY-SETTLED (err u204))
(define-constant ERR-INSUFFICIENT-DOCUMENTATION (err u205))
(define-constant ERR-CLAIM-DISPUTED (err u206))
(define-constant ERR-ADJUSTER-NOT-ASSIGNED (err u207))
(define-constant ERR-ASSESSMENT-INCOMPLETE (err u208))
(define-constant ERR-FRAUD-DETECTED (err u209))
(define-constant ERR-SETTLEMENT-LIMIT-EXCEEDED (err u210))
(define-constant MAX-CLAIM-AMOUNT u50000000) ;; $50M max claim
(define-constant MIN-CLAIM-AMOUNT u100) ;; $100 min claim
(define-constant FRAUD-THRESHOLD u80) ;; 80% fraud score threshold
(define-constant CONTRACT-OWNER tx-sender)

;; data vars
(define-data-var next-claim-id uint u1)
(define-data-var next-assessment-id uint u1)
(define-data-var total-claims-filed uint u0)
(define-data-var total-claims-settled uint u0)
(define-data-var total-payouts uint u0)
(define-data-var fraud-prevention-enabled bool true)

;; data maps
(define-map insurance-claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    claim-amount: uint,
    incident-type: (string-ascii 50),
    incident-date: uint,
    location: (string-ascii 100),
    description: (string-ascii 500),
    supporting-docs: (list 10 (string-ascii 200)),
    status: (string-ascii 30),
    filed-date: uint,
    adjuster-assigned: principal,
    assessment-complete: bool
  }
)

(define-map damage-assessments
  { assessment-id: uint }
  {
    claim-id: uint,
    adjuster: principal,
    damage-type: (string-ascii 50),
    assessed-amount: uint,
    cause-of-loss: (string-ascii 200),
    assessment-date: uint,
    photos: (list 20 (string-ascii 200)),
    report: (string-ascii 1000),
    recommended-payout: uint,
    assessment-status: (string-ascii 20)
  }
)

(define-map authorized-adjusters
  { adjuster: principal }
  {
    authorized: bool,
    specialization: (string-ascii 50),
    certification-level: uint,
    active-cases: uint,
    success-rate: uint
  }
)

(define-map claim-settlements
  { claim-id: uint }
  {
    settlement-amount: uint,
    deductible-applied: uint,
    net-payout: uint,
    settlement-date: uint,
    payment-method: (string-ascii 30),
    approved-by: principal,
    payment-reference: (string-ascii 100)
  }
)

(define-map fraud-checks
  { claim-id: uint }
  {
    fraud-score: uint,
    risk-indicators: (list 10 (string-ascii 100)),
    investigation-required: bool,
    investigator-assigned: principal,
    check-date: uint,
    status: (string-ascii 30)
  }
)

(define-map claim-disputes
  { dispute-id: uint }
  {
    claim-id: uint,
    disputing-party: principal,
    dispute-reason: (string-ascii 500),
    evidence: (list 10 (string-ascii 200)),
    dispute-date: uint,
    resolution-status: (string-ascii 30),
    arbitrator-assigned: principal
  }
)

(define-map settlement-schedules
  { schedule-id: uint }
  {
    claim-id: uint,
    total-amount: uint,
    installments: uint,
    payment-frequency: (string-ascii 20),
    next-payment-date: uint,
    remaining-balance: uint
  }
)

(define-map adjuster-performance
  { adjuster: principal, period: uint }
  {
    cases-handled: uint,
    average-settlement-time: uint,
    accuracy-score: uint,
    client-satisfaction: uint,
    fraud-detection-rate: uint
  }
)

;; public functions

;; File insurance claim
(define-public (file-claim (policy-id uint) (claim-amount uint) (incident-type (string-ascii 50)) (incident-date uint) (location (string-ascii 100)) (description (string-ascii 500)) (supporting-docs (list 10 (string-ascii 200))))
  (let
    (
      (claim-id (var-get next-claim-id))
    )
    (asserts! (> claim-amount MIN-CLAIM-AMOUNT) ERR-INVALID-CLAIM-AMOUNT)
    (asserts! (<= claim-amount MAX-CLAIM-AMOUNT) ERR-INVALID-CLAIM-AMOUNT)
    (asserts! (> (len supporting-docs) u0) ERR-INSUFFICIENT-DOCUMENTATION)
    (asserts! (> incident-date u0) ERR-INVALID-CLAIM-AMOUNT)
    
    (map-set insurance-claims
      { claim-id: claim-id }
      {
        policy-id: policy-id,
        claimant: tx-sender,
        claim-amount: claim-amount,
        incident-type: incident-type,
        incident-date: incident-date,
        location: location,
        description: description,
        supporting-docs: supporting-docs,
        status: "filed",
        filed-date: stacks-block-height,
        adjuster-assigned: CONTRACT-OWNER, ;; Placeholder until assigned
        assessment-complete: false
      }
    )
    
    ;; Trigger fraud check if enabled
    (if (var-get fraud-prevention-enabled)
      (unwrap-panic (initiate-fraud-check claim-id))
      true
    )
    
    (var-set next-claim-id (+ claim-id u1))
    (var-set total-claims-filed (+ (var-get total-claims-filed) u1))
    
    (ok claim-id)
  )
)

;; Assign adjuster to claim
(define-public (assign-adjuster (claim-id uint) (adjuster principal))
  (let
    (
      (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
      (adjuster-info (unwrap! (map-get? authorized-adjusters { adjuster: adjuster }) ERR-NOT-AUTHORIZED))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-adjuster-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (get authorized adjuster-info) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status claim) "filed") ERR-CLAIM-ALREADY-SETTLED)
    
    (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim { adjuster-assigned: adjuster, status: "under-review" })
    )
    
    ;; Update adjuster active cases
    (map-set authorized-adjusters
      { adjuster: adjuster }
      (merge adjuster-info { active-cases: (+ (get active-cases adjuster-info) u1) })
    )
    
    (ok true)
  )
)

;; Submit damage assessment
(define-public (submit-assessment (claim-id uint) (damage-type (string-ascii 50)) (assessed-amount uint) (cause-of-loss (string-ascii 200)) (photos (list 20 (string-ascii 200))) (report (string-ascii 1000)) (recommended-payout uint))
  (let
    (
      (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
      (assessment-id (var-get next-assessment-id))
    )
    (asserts! (is-eq tx-sender (get adjuster-assigned claim)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status claim) "under-review") ERR-ASSESSMENT-INCOMPLETE)
    (asserts! (> assessed-amount u0) ERR-INVALID-CLAIM-AMOUNT)
    (asserts! (> (len photos) u0) ERR-INSUFFICIENT-DOCUMENTATION)
    
    (map-set damage-assessments
      { assessment-id: assessment-id }
      {
        claim-id: claim-id,
        adjuster: tx-sender,
        damage-type: damage-type,
        assessed-amount: assessed-amount,
        cause-of-loss: cause-of-loss,
        assessment-date: stacks-block-height,
        photos: photos,
        report: report,
        recommended-payout: recommended-payout,
        assessment-status: "complete"
      }
    )
    
    ;; Update claim status
    (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim { assessment-complete: true, status: "assessed" })
    )
    
    (var-set next-assessment-id (+ assessment-id u1))
    
    (ok assessment-id)
  )
)

;; Process settlement
(define-public (process-settlement (claim-id uint) (settlement-amount uint) (deductible uint))
  (let
    (
      (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
      (net-payout (- settlement-amount deductible))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-adjuster-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (get assessment-complete claim) ERR-ASSESSMENT-INCOMPLETE)
    (asserts! (is-eq (get status claim) "assessed") ERR-CLAIM-ALREADY-SETTLED)
    (asserts! (> settlement-amount u0) ERR-INVALID-CLAIM-AMOUNT)
    (asserts! (<= settlement-amount (get claim-amount claim)) ERR-SETTLEMENT-LIMIT-EXCEEDED)
    
    ;; Check for fraud flags
    (let
      (
        (fraud-check (map-get? fraud-checks { claim-id: claim-id }))
      )
      (match fraud-check
        some-check (asserts! (< (get fraud-score some-check) FRAUD-THRESHOLD) ERR-FRAUD-DETECTED)
        true
      )
    )
    
    (map-set claim-settlements
      { claim-id: claim-id }
      {
        settlement-amount: settlement-amount,
        deductible-applied: deductible,
        net-payout: net-payout,
        settlement-date: stacks-block-height,
        payment-method: "direct-transfer",
        approved-by: tx-sender,
        payment-reference: ""
      }
    )
    
    ;; Update claim status
    (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim { status: "settled" })
    )
    
    ;; Update statistics
    (var-set total-claims-settled (+ (var-get total-claims-settled) u1))
    (var-set total-payouts (+ (var-get total-payouts) net-payout))
    
    ;; Reduce adjuster active cases
    (let
      (
        (adjuster-info (unwrap! (map-get? authorized-adjusters { adjuster: (get adjuster-assigned claim) }) ERR-NOT-AUTHORIZED))
      )
      (map-set authorized-adjusters
        { adjuster: (get adjuster-assigned claim) }
        (merge adjuster-info { active-cases: (- (get active-cases adjuster-info) u1) })
      )
    )
    
    (ok net-payout)
  )
)

;; Register authorized adjuster
(define-public (register-adjuster (adjuster principal) (specialization (string-ascii 50)) (certification-level uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> certification-level u0) ERR-NOT-AUTHORIZED)
    
    (map-set authorized-adjusters
      { adjuster: adjuster }
      {
        authorized: true,
        specialization: specialization,
        certification-level: certification-level,
        active-cases: u0,
        success-rate: u95 ;; Default high success rate
      }
    )
    
    (ok true)
  )
)

;; Dispute claim settlement
(define-public (dispute-settlement (claim-id uint) (dispute-reason (string-ascii 500)) (evidence (list 10 (string-ascii 200))))
  (let
    (
      (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
      (dispute-id (+ claim-id u5000)) ;; Simple dispute ID generation
    )
    (asserts! (is-eq tx-sender (get claimant claim)) ERR-NOT-AUTHORIZED)
    (asserts! (or (is-eq (get status claim) "assessed") (is-eq (get status claim) "settled")) ERR-CLAIM-NOT-FOUND)
    (asserts! (> (len evidence) u0) ERR-INSUFFICIENT-DOCUMENTATION)
    
    (map-set claim-disputes
      { dispute-id: dispute-id }
      {
        claim-id: claim-id,
        disputing-party: tx-sender,
        dispute-reason: dispute-reason,
        evidence: evidence,
        dispute-date: stacks-block-height,
        resolution-status: "pending",
        arbitrator-assigned: CONTRACT-OWNER
      }
    )
    
    ;; Update claim status
    (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim { status: "disputed" })
    )
    
    (ok dispute-id)
  )
)

;; Update fraud check results
(define-public (update-fraud-check (claim-id uint) (fraud-score uint) (risk-indicators (list 10 (string-ascii 100))) (investigation-required bool))
  (let
    (
      (claim (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-CLAIM-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-adjuster-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (<= fraud-score u100) ERR-INVALID-CLAIM-AMOUNT)
    
    (map-set fraud-checks
      { claim-id: claim-id }
      {
        fraud-score: fraud-score,
        risk-indicators: risk-indicators,
        investigation-required: investigation-required,
        investigator-assigned: CONTRACT-OWNER,
        check-date: stacks-block-height,
        status: (if investigation-required "investigation-required" "cleared")
      }
    )
    
    (ok true)
  )
)

;; read only functions

;; Get claim information
(define-read-only (get-claim-info (claim-id uint))
  (map-get? insurance-claims { claim-id: claim-id })
)

;; Get damage assessment
(define-read-only (get-assessment-info (assessment-id uint))
  (map-get? damage-assessments { assessment-id: assessment-id })
)

;; Get settlement information
(define-read-only (get-settlement-info (claim-id uint))
  (map-get? claim-settlements { claim-id: claim-id })
)

;; Check if adjuster is authorized
(define-read-only (is-adjuster-authorized (adjuster principal))
  (default-to false (get authorized (map-get? authorized-adjusters { adjuster: adjuster })))
)

;; Get fraud check results
(define-read-only (get-fraud-check (claim-id uint))
  (map-get? fraud-checks { claim-id: claim-id })
)

;; Get dispute information
(define-read-only (get-dispute-info (dispute-id uint))
  (map-get? claim-disputes { dispute-id: dispute-id })
)

;; Get claims statistics
(define-read-only (get-claims-statistics)
  {
    total-filed: (var-get total-claims-filed),
    total-settled: (var-get total-claims-settled),
    total-payouts: (var-get total-payouts),
    settlement-rate: (if (> (var-get total-claims-filed) u0)
                       (/ (* (var-get total-claims-settled) u100) (var-get total-claims-filed))
                       u0)
  }
)

;; Calculate settlement estimate
(define-read-only (calculate-settlement-estimate (claim-id uint) (deductible uint))
  (match (get-assessment-info claim-id)
    some-assessment (let
                      (
                        (recommended (get recommended-payout some-assessment))
                      )
                      (if (> recommended deductible)
                        (- recommended deductible)
                        u0
                      )
                    )
    u0
  )
)

;; Get adjuster performance
(define-read-only (get-adjuster-performance (adjuster principal) (period uint))
  (map-get? adjuster-performance { adjuster: adjuster, period: period })
)

;; private functions

;; Initiate fraud check
(define-private (initiate-fraud-check (claim-id uint))
  (let
    (
      (initial-score u25) ;; Base fraud score
      (basic-indicators (list "new-claimant" "high-amount"))
    )
    (map-set fraud-checks
      { claim-id: claim-id }
      {
        fraud-score: initial-score,
        risk-indicators: basic-indicators,
        investigation-required: false,
        investigator-assigned: CONTRACT-OWNER,
        check-date: stacks-block-height,
        status: "initial-check"
      }
    )
    
    (ok true)
  )
)

;; Calculate fraud risk score
(define-private (calculate-fraud-risk (claim-id uint) (claim-amount uint) (incident-type (string-ascii 50)))
  ;; Simplified fraud calculation - real implementation would be more complex
  (if (> claim-amount u1000000) ;; High value claims have higher fraud risk
    u60
    u30
  )
)

