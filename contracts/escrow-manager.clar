;; title: escrow-manager
;; version: 1.0.0
;; summary: Smart contract for managing medical service escrow payments
;; description: Secure escrow system for prepaid medical services with multi-party verification

;; ERROR CONSTANTS
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ESCROW-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-FUNDS (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-ALREADY-EXISTS (err u104))
(define-constant ERR-TREATMENT-NOT-COMPLETED (err u105))
(define-constant ERR-DISPUTE-ACTIVE (err u106))
(define-constant ERR-INVALID-AMOUNT (err u107))
(define-constant ERR-CLINIC-NOT-REGISTERED (err u108))

;; ESCROW STATUS CONSTANTS
(define-constant STATUS-PENDING u0)
(define-constant STATUS-CONFIRMED u1)
(define-constant STATUS-TREATMENT-COMPLETED u2)
(define-constant STATUS-FUNDS-RELEASED u3)
(define-constant STATUS-CANCELLED u4)
(define-constant STATUS-DISPUTED u5)

;; MINIMUM AND MAXIMUM VALUES
(define-constant MIN-ESCROW-AMOUNT u1000000) ;; 1 STX minimum
(define-constant MAX-ESCROW-AMOUNT u1000000000000) ;; 1 million STX maximum
(define-constant DISPUTE-PERIOD u144) ;; 144 blocks (~24 hours)
(define-constant PLATFORM-FEE-RATE u250) ;; 2.5% platform fee

;; DATA VARIABLES
(define-data-var contract-owner principal tx-sender)
(define-data-var next-escrow-id uint u1)
(define-data-var total-escrows uint u0)
(define-data-var total-value-locked uint u0)
(define-data-var platform-fee-wallet principal tx-sender)

;; ESCROW DATA STRUCTURE
(define-map escrows
  { escrow-id: uint }
  {
    patient: principal,
    clinic: principal,
    service-id: uint,
    amount: uint,
    status: uint,
    created-at: uint,
    confirmed-at: uint,
    completed-at: uint,
    released-at: uint,
    treatment-hash: (buff 32),
    dispute-deadline: uint,
    notes: (string-ascii 200)
  }
)

;; SERVICE DEFINITIONS
(define-map services
  { service-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 300),
    base-price: uint,
    duration: uint,
    clinic: principal,
    active: bool
  }
)

;; TREATMENT VERIFICATION
(define-map treatment-verifications
  { escrow-id: uint }
  {
    patient-confirmed: bool,
    clinic-confirmed: bool,
    third-party-verifier: (optional principal),
    verification-hash: (buff 32),
    completion-timestamp: uint
  }
)

;; DISPUTE MANAGEMENT
(define-map disputes
  { escrow-id: uint }
  {
    initiator: principal,
    reason: (string-ascii 300),
    created-at: uint,
    resolved: bool,
    resolution: (string-ascii 300),
    resolver: (optional principal)
  }
)

;; PLATFORM STATISTICS
(define-map platform-stats
  { metric: (string-ascii 20) }
  { value: uint }
)

;; CREATE ESCROW
(define-public (create-escrow (clinic principal) (service-id uint) (amount uint) (notes (string-ascii 200)))
  (let
    (
      (escrow-id (var-get next-escrow-id))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate inputs
    (asserts! (>= amount MIN-ESCROW-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (<= amount MAX-ESCROW-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (is-some (map-get? services { service-id: service-id })) ERR-CLINIC-NOT-REGISTERED)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Create escrow record
    (map-set escrows
      { escrow-id: escrow-id }
      {
        patient: tx-sender,
        clinic: clinic,
        service-id: service-id,
        amount: amount,
        status: STATUS-PENDING,
        created-at: current-time,
        confirmed-at: u0,
        completed-at: u0,
        released-at: u0,
        treatment-hash: 0x00,
        dispute-deadline: (+ current-time DISPUTE-PERIOD),
        notes: notes
      }
    )
    
    ;; Update counters
    (var-set next-escrow-id (+ escrow-id u1))
    (var-set total-escrows (+ (var-get total-escrows) u1))
    (var-set total-value-locked (+ (var-get total-value-locked) amount))
    
    ;; Log event
    (print { event: "escrow-created", escrow-id: escrow-id, patient: tx-sender, clinic: clinic, amount: amount })
    (ok escrow-id)
  )
)

;; CONFIRM APPOINTMENT BY CLINIC
(define-public (confirm-appointment (escrow-id uint))
  (let
    (
      (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate caller and status
    (asserts! (is-eq tx-sender (get clinic escrow-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status escrow-data) STATUS-PENDING) ERR-INVALID-STATUS)
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data {
        status: STATUS-CONFIRMED,
        confirmed-at: current-time
      })
    )
    
    (print { event: "appointment-confirmed", escrow-id: escrow-id, clinic: tx-sender })
    (ok true)
  )
)

;; VERIFY TREATMENT COMPLETION
(define-public (verify-treatment (escrow-id uint) (treatment-hash (buff 32)))
  (let
    (
      (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (existing-verification (default-to 
        { patient-confirmed: false, clinic-confirmed: false, third-party-verifier: none, verification-hash: 0x00, completion-timestamp: u0 }
        (map-get? treatment-verifications { escrow-id: escrow-id })
      ))
    )
    ;; Validate status and authorization
    (asserts! (is-eq (get status escrow-data) STATUS-CONFIRMED) ERR-INVALID-STATUS)
    (asserts! (or (is-eq tx-sender (get patient escrow-data)) (is-eq tx-sender (get clinic escrow-data))) ERR-NOT-AUTHORIZED)
    
    ;; Update verification based on caller
    (if (is-eq tx-sender (get patient escrow-data))
      ;; Patient verification
      (map-set treatment-verifications
        { escrow-id: escrow-id }
        (merge existing-verification {
          patient-confirmed: true,
          verification-hash: treatment-hash,
          completion-timestamp: current-time
        })
      )
      ;; Clinic verification  
      (map-set treatment-verifications
        { escrow-id: escrow-id }
        (merge existing-verification {
          clinic-confirmed: true,
          verification-hash: treatment-hash,
          completion-timestamp: current-time
        })
      )
    )
    
    ;; Check if both parties have confirmed and update status if needed
    (let
      ((updated-verification (unwrap-panic (map-get? treatment-verifications { escrow-id: escrow-id }))))
      (if (and (get patient-confirmed updated-verification) (get clinic-confirmed updated-verification))
        (begin
          ;; Mark treatment as completed
          (map-set escrows
            { escrow-id: escrow-id }
            (merge escrow-data {
              status: STATUS-TREATMENT-COMPLETED,
              completed-at: current-time,
              treatment-hash: treatment-hash
            })
          )
          (print { event: "treatment-completed", escrow-id: escrow-id })
        )
        (print { event: "treatment-verification-partial", escrow-id: escrow-id, caller: tx-sender })
      )
    )
    (ok true)
  )
)

;; RELEASE FUNDS TO CLINIC
(define-public (release-funds (escrow-id uint))
  (let
    (
      (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (platform-fee (/ (* (get amount escrow-data) PLATFORM-FEE-RATE) u10000))
      (clinic-payment (- (get amount escrow-data) platform-fee))
    )
    ;; Validate status and authorization
    (asserts! (is-eq (get status escrow-data) STATUS-TREATMENT-COMPLETED) ERR-TREATMENT-NOT-COMPLETED)
    (asserts! (or (is-eq tx-sender (get patient escrow-data)) (is-eq tx-sender (get clinic escrow-data))) ERR-NOT-AUTHORIZED)
    
    ;; Transfer funds
    (try! (as-contract (stx-transfer? clinic-payment tx-sender (get clinic escrow-data))))
    (try! (as-contract (stx-transfer? platform-fee tx-sender (var-get platform-fee-wallet))))
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data {
        status: STATUS-FUNDS-RELEASED,
        released-at: current-time
      })
    )
    
    ;; Update total value locked
    (var-set total-value-locked (- (var-get total-value-locked) (get amount escrow-data)))
    
    (print { event: "funds-released", escrow-id: escrow-id, clinic-payment: clinic-payment, platform-fee: platform-fee })
    (ok true)
  )
)

;; INITIATE DISPUTE
(define-public (initiate-dispute (escrow-id uint) (reason (string-ascii 300)))
  (let
    (
      (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate caller and conditions
    (asserts! (or (is-eq tx-sender (get patient escrow-data)) (is-eq tx-sender (get clinic escrow-data))) ERR-NOT-AUTHORIZED)
    (asserts! (<= current-time (get dispute-deadline escrow-data)) ERR-DISPUTE-ACTIVE)
    (asserts! (not (is-eq (get status escrow-data) STATUS-FUNDS-RELEASED)) ERR-INVALID-STATUS)
    
    ;; Create dispute record
    (map-set disputes
      { escrow-id: escrow-id }
      {
        initiator: tx-sender,
        reason: reason,
        created-at: current-time,
        resolved: false,
        resolution: "",
        resolver: none
      }
    )
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS-DISPUTED })
    )
    
    (print { event: "dispute-initiated", escrow-id: escrow-id, initiator: tx-sender, reason: reason })
    (ok true)
  )
)

;; CANCEL ESCROW (only if pending)
(define-public (cancel-escrow (escrow-id uint))
  (let
    (
      (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Only patient can cancel pending escrow
    (asserts! (is-eq tx-sender (get patient escrow-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status escrow-data) STATUS-PENDING) ERR-INVALID-STATUS)
    
    ;; Refund patient
    (try! (as-contract (stx-transfer? (get amount escrow-data) tx-sender (get patient escrow-data))))
    
    ;; Update status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS-CANCELLED })
    )
    
    ;; Update total value locked
    (var-set total-value-locked (- (var-get total-value-locked) (get amount escrow-data)))
    
    (print { event: "escrow-cancelled", escrow-id: escrow-id, refunded-amount: (get amount escrow-data) })
    (ok true)
  )
)

;; READ-ONLY FUNCTIONS

;; GET ESCROW DETAILS
(define-read-only (get-escrow (escrow-id uint))
  (map-get? escrows { escrow-id: escrow-id })
)

;; GET TREATMENT VERIFICATION STATUS
(define-read-only (get-verification-status (escrow-id uint))
  (map-get? treatment-verifications { escrow-id: escrow-id })
)

;; GET DISPUTE INFORMATION
(define-read-only (get-dispute-info (escrow-id uint))
  (map-get? disputes { escrow-id: escrow-id })
)

;; GET SERVICE DETAILS
(define-read-only (get-service (service-id uint))
  (map-get? services { service-id: service-id })
)

;; GET PLATFORM STATISTICS
(define-read-only (get-platform-stats)
  {
    total-escrows: (var-get total-escrows),
    total-value-locked: (var-get total-value-locked),
    next-escrow-id: (var-get next-escrow-id)
  }
)

;; CHECK ESCROW STATUS
(define-read-only (get-escrow-status (escrow-id uint))
  (match (map-get? escrows { escrow-id: escrow-id })
    escrow-data (some (get status escrow-data))
    none
  )
)

;; GET PATIENT ESCROWS
(define-read-only (get-patient-escrows (patient principal))
  ;; This would need to be implemented with proper indexing in a production system
  (ok true)
)

;; ADMIN FUNCTIONS (Owner only)

;; SET PLATFORM FEE WALLET
(define-public (set-platform-fee-wallet (new-wallet principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (var-set platform-fee-wallet new-wallet)
    (print { event: "platform-fee-wallet-updated", new-wallet: new-wallet })
    (ok true)
  )
)

;; REGISTER SERVICE (Admin function)
(define-public (register-service (service-id uint) (name (string-ascii 100)) (description (string-ascii 300)) 
                                (base-price uint) (duration uint) (clinic principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? services { service-id: service-id })) ERR-ALREADY-EXISTS)
    
    (map-set services
      { service-id: service-id }
      {
        name: name,
        description: description,
        base-price: base-price,
        duration: duration,
        clinic: clinic,
        active: true
      }
    )
    
    (print { event: "service-registered", service-id: service-id, clinic: clinic, name: name })
    (ok true)
  )
)
