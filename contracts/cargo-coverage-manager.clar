;; cargo-coverage-manager
;; Manages insurance policy creation and coverage for shipping cargo,
;; handles premium calculations, risk assessment, and provides instant coverage

;; constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-POLICY-NOT-FOUND (err u101))
(define-constant ERR-INVALID-COVERAGE-AMOUNT (err u102))
(define-constant ERR-INSUFFICIENT-PREMIUM (err u103))
(define-constant ERR-POLICY-EXPIRED (err u104))
(define-constant ERR-POLICY-ALREADY-EXISTS (err u105))
(define-constant ERR-INVALID-RISK-SCORE (err u106))
(define-constant ERR-COVERAGE-LIMIT-EXCEEDED (err u107))
(define-constant ERR-ROUTE-NOT-SUPPORTED (err u108))
(define-constant ERR-CARGO-TYPE-RESTRICTED (err u109))
(define-constant MAX-COVERAGE-AMOUNT u100000000) ;; $100M max coverage
(define-constant MIN-COVERAGE-AMOUNT u10000) ;; $10K min coverage
(define-constant BASE-PREMIUM-RATE u250) ;; 2.5% base rate (in basis points)
(define-constant CONTRACT-OWNER tx-sender)

;; data vars
(define-data-var next-policy-id uint u1)
(define-data-var next-route-id uint u1)
(define-data-var total-policies uint u0)
(define-data-var total-coverage-issued uint u0)
(define-data-var underwriting-fund uint u0)

;; data maps
(define-map insurance-policies
  { policy-id: uint }
  {
    policyholder: principal,
    cargo-value: uint,
    coverage-amount: uint,
    premium-paid: uint,
    policy-type: (string-ascii 30),
    route-id: uint,
    cargo-type: (string-ascii 50),
    issue-date: uint,
    expiry-date: uint,
    status: (string-ascii 20),
    risk-score: uint
  }
)

(define-map shipping-routes
  { route-id: uint }
  {
    origin: (string-ascii 100),
    destination: (string-ascii 100),
    route-type: (string-ascii 30),
    risk-multiplier: uint,
    transit-time: uint,
    weather-risk: uint,
    piracy-risk: uint,
    port-risk: uint,
    status: (string-ascii 20)
  }
)

(define-map cargo-types
  { cargo-type: (string-ascii 50) }
  {
    risk-category: (string-ascii 30),
    base-multiplier: uint,
    restricted: bool,
    special-handling: bool,
    min-premium: uint,
    max-coverage: uint
  }
)

(define-map premium-calculations
  { calculation-id: uint }
  {
    policy-id: uint,
    base-premium: uint,
    risk-adjustment: uint,
    route-adjustment: uint,
    cargo-adjustment: uint,
    total-premium: uint,
    calculated-by: principal,
    calculation-date: uint
  }
)

(define-map coverage-limits
  { limit-type: (string-ascii 30) }
  {
    max-single-risk: uint,
    max-route-exposure: uint,
    max-cargo-type: uint,
    utilization-threshold: uint
  }
)

(define-map authorized-underwriters
  { underwriter: principal }
  { authorized: bool, authority-level: uint, specialization: (string-ascii 50) }
)

(define-map policy-endorsements
  { policy-id: uint, endorsement-id: uint }
  {
    endorsement-type: (string-ascii 30),
    coverage-change: int,
    premium-change: int,
    effective-date: uint,
    reason: (string-ascii 200)
  }
)

(define-map risk-assessments
  { assessment-id: uint }
  {
    policy-id: uint,
    assessor: principal,
    risk-factors: (list 10 uint),
    overall-score: uint,
    assessment-date: uint,
    validity-period: uint
  }
)

;; public functions

;; Create new insurance policy
(define-public (create-policy (cargo-value uint) (coverage-amount uint) (policy-type (string-ascii 30)) (route-id uint) (cargo-type (string-ascii 50)) (duration uint))
  (let
    (
      (policy-id (var-get next-policy-id))
      (route (unwrap! (map-get? shipping-routes { route-id: route-id }) ERR-ROUTE-NOT-SUPPORTED))
      (cargo-info (unwrap! (map-get? cargo-types { cargo-type: cargo-type }) ERR-CARGO-TYPE-RESTRICTED))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-underwriter-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= coverage-amount MIN-COVERAGE-AMOUNT) (<= coverage-amount MAX-COVERAGE-AMOUNT)) ERR-INVALID-COVERAGE-AMOUNT)
    (asserts! (not (get restricted cargo-info)) ERR-CARGO-TYPE-RESTRICTED)
    (asserts! (> duration u0) ERR-INVALID-COVERAGE-AMOUNT)
    
    ;; Calculate risk score and premium
    (let
      (
        (risk-score (calculate-risk-score route-id cargo-type cargo-value))
        (premium (calculate-premium cargo-value coverage-amount risk-score route-id cargo-type))
      )
      (map-set insurance-policies
        { policy-id: policy-id }
        {
          policyholder: tx-sender,
          cargo-value: cargo-value,
          coverage-amount: coverage-amount,
          premium-paid: premium,
          policy-type: policy-type,
          route-id: route-id,
          cargo-type: cargo-type,
          issue-date: stacks-block-height,
          expiry-date: (+ stacks-block-height duration),
          status: "active",
          risk-score: risk-score
        }
      )
      
      (var-set next-policy-id (+ policy-id u1))
      (var-set total-policies (+ (var-get total-policies) u1))
      (var-set total-coverage-issued (+ (var-get total-coverage-issued) coverage-amount))
      
      (ok { policy-id: policy-id, premium: premium, risk-score: risk-score })
    )
  )
)

;; Register new shipping route
(define-public (register-route (origin (string-ascii 100)) (destination (string-ascii 100)) (route-type (string-ascii 30)) (risk-multiplier uint) (transit-time uint))
  (let
    (
      (route-id (var-get next-route-id))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-underwriter-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (> risk-multiplier u0) (< risk-multiplier u1000)) ERR-INVALID-RISK-SCORE)
    
    (map-set shipping-routes
      { route-id: route-id }
      {
        origin: origin,
        destination: destination,
        route-type: route-type,
        risk-multiplier: risk-multiplier,
        transit-time: transit-time,
        weather-risk: u100, ;; Default values
        piracy-risk: u50,
        port-risk: u75,
        status: "active"
      }
    )
    
    (var-set next-route-id (+ route-id u1))
    
    (ok route-id)
  )
)

;; Register cargo type
(define-public (register-cargo-type (cargo-type (string-ascii 50)) (risk-category (string-ascii 30)) (base-multiplier uint) (max-coverage uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> max-coverage u0) ERR-INVALID-COVERAGE-AMOUNT)
    
    (map-set cargo-types
      { cargo-type: cargo-type }
      {
        risk-category: risk-category,
        base-multiplier: base-multiplier,
        restricted: false,
        special-handling: false,
        min-premium: u1000, ;; Default minimum
        max-coverage: max-coverage
      }
    )
    
    (ok true)
  )
)

;; Activate coverage for policy
(define-public (activate-coverage (policy-id uint) (shipment-id (string-ascii 100)))
  (let
    (
      (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get policyholder policy)) (is-underwriter-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status policy) "active") ERR-POLICY-EXPIRED)
    (asserts! (> (get expiry-date policy) stacks-block-height) ERR-POLICY-EXPIRED)
    
    (map-set insurance-policies
      { policy-id: policy-id }
      (merge policy { status: "coverage-active" })
    )
    
    (ok true)
  )
)

;; Update route risk factors
(define-public (update-route-risk (route-id uint) (weather-risk uint) (piracy-risk uint) (port-risk uint))
  (let
    (
      (route (unwrap! (map-get? shipping-routes { route-id: route-id }) ERR-ROUTE-NOT-SUPPORTED))
    )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-underwriter-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (<= weather-risk u1000) (<= piracy-risk u1000) (<= port-risk u1000)) ERR-INVALID-RISK-SCORE)
    
    (map-set shipping-routes
      { route-id: route-id }
      (merge route { weather-risk: weather-risk, piracy-risk: piracy-risk, port-risk: port-risk })
    )
    
    (ok true)
  )
)

;; Add policy endorsement
(define-public (add-endorsement (policy-id uint) (endorsement-type (string-ascii 30)) (coverage-change int) (premium-change int) (reason (string-ascii 200)))
  (let
    (
      (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
      (endorsement-id (+ policy-id u10000)) ;; Simple endorsement ID generation
    )
    (asserts! (or (is-eq tx-sender (get policyholder policy)) (is-underwriter-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status policy) "active") ERR-POLICY-EXPIRED)
    
    (map-set policy-endorsements
      { policy-id: policy-id, endorsement-id: endorsement-id }
      {
        endorsement-type: endorsement-type,
        coverage-change: coverage-change,
        premium-change: premium-change,
        effective-date: stacks-block-height,
        reason: reason
      }
    )
    
    ;; Update policy coverage if needed
    (if (> coverage-change 0)
      (map-set insurance-policies
        { policy-id: policy-id }
        (merge policy { coverage-amount: (+ (get coverage-amount policy) (to-uint coverage-change)) })
      )
      (if (< coverage-change 0)
        (map-set insurance-policies
          { policy-id: policy-id }
          (merge policy { coverage-amount: (- (get coverage-amount policy) (to-uint (- coverage-change))) })
        )
        true
      )
    )
    
    (ok endorsement-id)
  )
)

;; Fund underwriting pool
(define-public (fund-underwriting (amount uint))
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-underwriter-authorized tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-COVERAGE-AMOUNT)
    
    (var-set underwriting-fund (+ (var-get underwriting-fund) amount))
    
    (ok (var-get underwriting-fund))
  )
)

;; read only functions

;; Get policy information
(define-read-only (get-policy-info (policy-id uint))
  (map-get? insurance-policies { policy-id: policy-id })
)

;; Get route information
(define-read-only (get-route-info (route-id uint))
  (map-get? shipping-routes { route-id: route-id })
)

;; Get cargo type information
(define-read-only (get-cargo-info (cargo-type (string-ascii 50)))
  (map-get? cargo-types { cargo-type: cargo-type })
)

;; Calculate premium quote
(define-read-only (get-premium-quote (cargo-value uint) (coverage-amount uint) (route-id uint) (cargo-type (string-ascii 50)))
  (let
    (
      (risk-score (calculate-risk-score route-id cargo-type cargo-value))
    )
    (calculate-premium cargo-value coverage-amount risk-score route-id cargo-type)
  )
)

;; Check if underwriter is authorized
(define-read-only (is-underwriter-authorized (underwriter principal))
  (default-to false (get authorized (map-get? authorized-underwriters { underwriter: underwriter })))
)

;; Get total coverage statistics
(define-read-only (get-coverage-statistics)
  {
    total-policies: (var-get total-policies),
    total-coverage: (var-get total-coverage-issued),
    underwriting-fund: (var-get underwriting-fund)
  }
)

;; Get policy endorsements
(define-read-only (get-policy-endorsements (policy-id uint) (endorsement-id uint))
  (map-get? policy-endorsements { policy-id: policy-id, endorsement-id: endorsement-id })
)

;; Check coverage eligibility
(define-read-only (check-coverage-eligibility (cargo-value uint) (coverage-amount uint) (cargo-type (string-ascii 50)))
  (let
    (
      (cargo-info (map-get? cargo-types { cargo-type: cargo-type }))
    )
    (match cargo-info
      some-info (and 
                  (not (get restricted some-info))
                  (>= coverage-amount MIN-COVERAGE-AMOUNT)
                  (<= coverage-amount (get max-coverage some-info))
                  (<= coverage-amount MAX-COVERAGE-AMOUNT)
                )
      false
    )
  )
)

;; private functions

;; Calculate risk score based on multiple factors
(define-private (calculate-risk-score (route-id uint) (cargo-type (string-ascii 50)) (cargo-value uint))
  (let
    (
      (route (default-to { risk-multiplier: u100, weather-risk: u100, piracy-risk: u100, port-risk: u100 } 
                         (map-get? shipping-routes { route-id: route-id })))
      (cargo-info (default-to { base-multiplier: u100 } 
                              (map-get? cargo-types { cargo-type: cargo-type })))
      (value-factor (if (> cargo-value u1000000) u120 u100)) ;; Higher risk for high-value cargo
    )
    (let
      (
        (base-risk (get risk-multiplier route))
        (weather-factor (get weather-risk route))
        (piracy-factor (get piracy-risk route))
        (port-factor (get port-risk route))
        (cargo-factor (get base-multiplier cargo-info))
      )
      ;; Combine risk factors (simplified calculation)
      (/ (+ base-risk weather-factor piracy-factor port-factor cargo-factor value-factor) u6)
    )
  )
)

;; Calculate premium based on risk score and coverage
(define-private (calculate-premium (cargo-value uint) (coverage-amount uint) (risk-score uint) (route-id uint) (cargo-type (string-ascii 50)))
  (let
    (
      (base-premium (/ (* coverage-amount BASE-PREMIUM-RATE) u10000))
      (risk-adjustment (/ (* base-premium risk-score) u100))
      (minimum-premium u5000) ;; $50 minimum premium
    )
    (if (> risk-adjustment minimum-premium)
      risk-adjustment
      minimum-premium
    )
  )
)

