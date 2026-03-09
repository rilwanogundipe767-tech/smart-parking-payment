;; Smart Parking Payment System
;; A blockchain-enabled parking payment platform for automated session tracking and billing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-session-active (err u105))
(define-constant err-session-not-active (err u106))
(define-constant err-zone-full (err u107))
(define-constant err-invalid-zone (err u108))
(define-constant err-payment-failed (err u109))
(define-constant err-invalid-duration (err u110))
(define-constant err-vehicle-not-registered (err u111))
(define-constant err-dispute-exists (err u112))
(define-constant err-contract-paused (err u113))

;; Platform fee (1% = 100 basis points)
(define-constant platform-fee-basis-points u100)
(define-constant basis-points-divisor u10000)

;; Maximum values for safety
(define-constant max-hourly-rate u1000000) ;; 1 STX per hour maximum
(define-constant max-session-duration u720) ;; 30 days in hours
(define-constant min-hourly-rate u1000) ;; 0.001 STX minimum

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var total-zones uint u0)
(define-data-var total-sessions uint u0)
(define-data-var total-payments uint u0)
(define-data-var platform-balance uint u0)

;; Data Maps

;; Vehicle registration: maps license plate to owner
(define-map vehicles
  { license-plate: (string-ascii 20) }
  {
    owner: principal,
    registered-at: uint,
    active: bool
  }
)

;; Parking zones with rates and capacity
(define-map parking-zones
  { zone-id: uint }
  {
    zone-name: (string-ascii 50),
    operator: principal,
    hourly-rate: uint,
    max-capacity: uint,
    current-occupancy: uint,
    active: bool,
    created-at: uint
  }
)

;; Active parking sessions
(define-map active-sessions
  { session-id: uint }
  {
    vehicle-plate: (string-ascii 20),
    zone-id: uint,
    driver: principal,
    start-time: uint,
    hourly-rate: uint,
    active: bool
  }
)

;; Session index per vehicle (to find active session)
(define-map vehicle-active-session
  { license-plate: (string-ascii 20) }
  { session-id: uint }
)

;; Payment history
(define-map payment-records
  { payment-id: uint }
  {
    session-id: uint,
    driver: principal,
    zone-operator: principal,
    amount-paid: uint,
    platform-fee: uint,
    duration-hours: uint,
    timestamp: uint
  }
)

;; Disputes
(define-map disputes
  { dispute-id: uint }
  {
    payment-id: uint,
    disputer: principal,
    reason: (string-ascii 200),
    amount: uint,
    resolved: bool,
    created-at: uint
  }
)

;; Zone operator balances
(define-map operator-balances
  { operator: principal }
  { balance: uint }
)

;; Statistics per zone
(define-map zone-statistics
  { zone-id: uint }
  {
    total-sessions: uint,
    total-revenue: uint
  }
)

;; Read-only functions

(define-read-only (get-vehicle-info (license-plate (string-ascii 20)))
  (map-get? vehicles { license-plate: license-plate })
)

(define-read-only (get-zone-info (zone-id uint))
  (map-get? parking-zones { zone-id: zone-id })
)

(define-read-only (get-active-session (session-id uint))
  (map-get? active-sessions { session-id: session-id })
)

(define-read-only (get-vehicle-active-session (license-plate (string-ascii 20)))
  (map-get? vehicle-active-session { license-plate: license-plate })
)

(define-read-only (get-payment-record (payment-id uint))
  (map-get? payment-records { payment-id: payment-id })
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-operator-balance (operator principal))
  (default-to u0 (get balance (map-get? operator-balances { operator: operator })))
)

(define-read-only (get-zone-statistics (zone-id uint))
  (map-get? zone-statistics { zone-id: zone-id })
)

(define-read-only (get-total-zones)
  (var-get total-zones)
)

(define-read-only (get-total-sessions)
  (var-get total-sessions)
)

(define-read-only (get-total-payments)
  (var-get total-payments)
)

(define-read-only (get-platform-balance)
  (var-get platform-balance)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (calculate-fee (hourly-rate uint) (duration-hours uint))
  (let
    (
      (base-fee (* hourly-rate duration-hours))
      (platform-fee (/ (* base-fee platform-fee-basis-points) basis-points-divisor))
    )
    {
      base-fee: base-fee,
      platform-fee: platform-fee,
      total-fee: (+ base-fee platform-fee)
    }
  )
)

;; Public functions

;; Vehicle registration
(define-public (register-vehicle (license-plate (string-ascii 20)))
  (let
    (
      (existing-vehicle (map-get? vehicles { license-plate: license-plate }))
    )
    (asserts! (is-none existing-vehicle) err-already-exists)
    (ok (map-set vehicles
      { license-plate: license-plate }
      {
        owner: tx-sender,
        registered-at: stacks-block-height,
        active: true
      }
    ))
  )
)

;; Deactivate vehicle
(define-public (deactivate-vehicle (license-plate (string-ascii 20)))
  (let
    (
      (vehicle (unwrap! (map-get? vehicles { license-plate: license-plate }) err-not-found))
    )
    (asserts! (is-eq (get owner vehicle) tx-sender) err-unauthorized)
    (ok (map-set vehicles
      { license-plate: license-plate }
      (merge vehicle { active: false })
    ))
  )
)

;; Create parking zone
(define-public (create-parking-zone (zone-name (string-ascii 50)) (hourly-rate uint) (max-capacity uint))
  (let
    (
      (new-zone-id (+ (var-get total-zones) u1))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (and (>= hourly-rate min-hourly-rate) (<= hourly-rate max-hourly-rate)) err-invalid-amount)
    (asserts! (> max-capacity u0) err-invalid-amount)
    
    (map-set parking-zones
      { zone-id: new-zone-id }
      {
        zone-name: zone-name,
        operator: tx-sender,
        hourly-rate: hourly-rate,
        max-capacity: max-capacity,
        current-occupancy: u0,
        active: true,
        created-at: stacks-block-height
      }
    )
    
    (map-set zone-statistics
      { zone-id: new-zone-id }
      {
        total-sessions: u0,
        total-revenue: u0
      }
    )
    
    (var-set total-zones new-zone-id)
    (ok new-zone-id)
  )
)

;; Update zone rate
(define-public (update-zone-rate (zone-id uint) (new-hourly-rate uint))
  (let
    (
      (zone (unwrap! (map-get? parking-zones { zone-id: zone-id }) err-not-found))
    )
    (asserts! (is-eq (get operator zone) tx-sender) err-unauthorized)
    (asserts! (and (>= new-hourly-rate min-hourly-rate) (<= new-hourly-rate max-hourly-rate)) err-invalid-amount)
    
    (ok (map-set parking-zones
      { zone-id: zone-id }
      (merge zone { hourly-rate: new-hourly-rate })
    ))
  )
)

;; Deactivate zone
(define-public (deactivate-zone (zone-id uint))
  (let
    (
      (zone (unwrap! (map-get? parking-zones { zone-id: zone-id }) err-not-found))
    )
    (asserts! (is-eq (get operator zone) tx-sender) err-unauthorized)
    (ok (map-set parking-zones
      { zone-id: zone-id }
      (merge zone { active: false })
    ))
  )
)

;; Start parking session
(define-public (start-parking-session (license-plate (string-ascii 20)) (zone-id uint))
  (let
    (
      (vehicle (unwrap! (map-get? vehicles { license-plate: license-plate }) err-vehicle-not-registered))
      (zone (unwrap! (map-get? parking-zones { zone-id: zone-id }) err-invalid-zone))
      (new-session-id (+ (var-get total-sessions) u1))
      (existing-active-session (map-get? vehicle-active-session { license-plate: license-plate }))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-eq (get owner vehicle) tx-sender) err-unauthorized)
    (asserts! (get active vehicle) err-unauthorized)
    (asserts! (get active zone) err-invalid-zone)
    (asserts! (is-none existing-active-session) err-session-active)
    (asserts! (< (get current-occupancy zone) (get max-capacity zone)) err-zone-full)
    
    ;; Create session
    (map-set active-sessions
      { session-id: new-session-id }
      {
        vehicle-plate: license-plate,
        zone-id: zone-id,
        driver: tx-sender,
        start-time: stacks-block-height,
        hourly-rate: (get hourly-rate zone),
        active: true
      }
    )
    
    ;; Link vehicle to session
    (map-set vehicle-active-session
      { license-plate: license-plate }
      { session-id: new-session-id }
    )
    
    ;; Update zone occupancy
    (map-set parking-zones
      { zone-id: zone-id }
      (merge zone { current-occupancy: (+ (get current-occupancy zone) u1) })
    )
    
    (var-set total-sessions new-session-id)
    (ok new-session-id)
  )
)

;; End parking session and process payment
(define-public (end-parking-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? active-sessions { session-id: session-id }) err-not-found))
      (zone (unwrap! (map-get? parking-zones { zone-id: (get zone-id session) }) err-invalid-zone))
      (duration-blocks (- stacks-block-height (get start-time session)))
      (duration-hours (if (> duration-blocks u0) (+ (/ duration-blocks u144) u1) u1))
      (fee-calculation (calculate-fee (get hourly-rate session) duration-hours))
      (base-fee (get base-fee fee-calculation))
      (platform-fee (get platform-fee fee-calculation))
      (total-fee (get total-fee fee-calculation))
      (operator-payment base-fee)
      (new-payment-id (+ (var-get total-payments) u1))
      (zone-stats (default-to { total-sessions: u0, total-revenue: u0 } (map-get? zone-statistics { zone-id: (get zone-id session) })))
      (current-operator-balance (get-operator-balance (get operator zone)))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-eq (get driver session) tx-sender) err-unauthorized)
    (asserts! (get active session) err-session-not-active)
    (asserts! (<= duration-hours max-session-duration) err-invalid-duration)
    
    ;; Transfer payment from driver
    (unwrap! (stx-transfer? total-fee tx-sender (as-contract tx-sender)) err-payment-failed)
    
    ;; Update operator balance
    (map-set operator-balances
      { operator: (get operator zone) }
      { balance: (+ current-operator-balance operator-payment) }
    )
    
    ;; Update platform balance
    (var-set platform-balance (+ (var-get platform-balance) platform-fee))
    
    ;; Deactivate session
    (map-set active-sessions
      { session-id: session-id }
      (merge session { active: false })
    )
    
    ;; Remove vehicle active session link
    (map-delete vehicle-active-session { license-plate: (get vehicle-plate session) })
    
    ;; Update zone occupancy
    (map-set parking-zones
      { zone-id: (get zone-id session) }
      (merge zone { current-occupancy: (- (get current-occupancy zone) u1) })
    )
    
    ;; Record payment
    (map-set payment-records
      { payment-id: new-payment-id }
      {
        session-id: session-id,
        driver: tx-sender,
        zone-operator: (get operator zone),
        amount-paid: base-fee,
        platform-fee: platform-fee,
        duration-hours: duration-hours,
        timestamp: stacks-block-height
      }
    )
    
    ;; Update zone statistics
    (map-set zone-statistics
      { zone-id: (get zone-id session) }
      {
        total-sessions: (+ (get total-sessions zone-stats) u1),
        total-revenue: (+ (get total-revenue zone-stats) base-fee)
      }
    )
    
    (var-set total-payments new-payment-id)
    (ok {
      payment-id: new-payment-id,
      amount: total-fee,
      duration: duration-hours
    })
  )
)

;; Operator withdraw balance
(define-public (withdraw-operator-balance (amount uint))
  (let
    (
      (current-balance (get-operator-balance tx-sender))
    )
    (asserts! (>= current-balance amount) err-invalid-amount)
    
    ;; Transfer from contract to operator
    (unwrap! (as-contract (stx-transfer? amount tx-sender tx-sender)) err-payment-failed)
    
    ;; Update balance
    (map-set operator-balances
      { operator: tx-sender }
      { balance: (- current-balance amount) }
    )
    
    (ok amount)
  )
)

;; File dispute
(define-public (file-dispute (payment-id uint) (reason (string-ascii 200)))
  (let
    (
      (payment (unwrap! (map-get? payment-records { payment-id: payment-id }) err-not-found))
      (dispute-id (+ payment-id u1000000))
    )
    (asserts! (is-eq (get driver payment) tx-sender) err-unauthorized)
    (asserts! (is-none (map-get? disputes { dispute-id: dispute-id })) err-dispute-exists)
    
    (ok (map-set disputes
      { dispute-id: dispute-id }
      {
        payment-id: payment-id,
        disputer: tx-sender,
        reason: reason,
        amount: (get amount-paid payment),
        resolved: false,
        created-at: stacks-block-height
      }
    ))
  )
)

;; Resolve dispute (owner only)
(define-public (resolve-dispute (dispute-id uint) (refund bool))
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) err-not-found))
      (payment (unwrap! (map-get? payment-records { payment-id: (get payment-id dispute) }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get resolved dispute)) err-not-found)
    
    (if refund
      (begin
        ;; Process refund
        (unwrap! (as-contract (stx-transfer? (get amount dispute) tx-sender (get disputer dispute))) err-payment-failed)
        
        ;; Deduct from operator balance
        (let
          (
            (operator-balance (get-operator-balance (get zone-operator payment)))
          )
          (map-set operator-balances
            { operator: (get zone-operator payment) }
            { balance: (- operator-balance (get amount dispute)) }
          )
        )
      )
      true
    )
    
    ;; Mark dispute as resolved
    (ok (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute { resolved: true })
    ))
  )
)

;; Admin functions

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set contract-paused (not (var-get contract-paused))))
  )
)

(define-public (withdraw-platform-fees (amount uint))
  (let
    (
      (current-balance (var-get platform-balance))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount current-balance) err-invalid-amount)
    
    (unwrap! (as-contract (stx-transfer? amount tx-sender contract-owner)) err-payment-failed)
    (var-set platform-balance (- current-balance amount))
    (ok amount)
  )
)

;; title: parking-payment
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

