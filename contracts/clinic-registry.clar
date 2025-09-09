;; title: clinic-registry
;; version: 1.0.0
;; summary: Healthcare provider registration and service management system
;; description: Comprehensive registry for medical clinics, providers, and service offerings

;; ERROR CONSTANTS
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-CLINIC-NOT-FOUND (err u201))
(define-constant ERR-CLINIC-EXISTS (err u202))
(define-constant ERR-INVALID-DATA (err u203))
(define-constant ERR-SERVICE-NOT-FOUND (err u204))
(define-constant ERR-CREDENTIAL-INVALID (err u205))
(define-constant ERR-INSUFFICIENT-RATING (err u206))
(define-constant ERR-ALREADY-RATED (err u207))
(define-constant ERR-INVALID-SPECIALIZATION (err u208))

;; STATUS CONSTANTS
(define-constant STATUS-PENDING u0)
(define-constant STATUS-VERIFIED u1)
(define-constant STATUS-SUSPENDED u2)
(define-constant STATUS-INACTIVE u3)

;; SPECIALIZATION CONSTANTS
(define-constant SPECIALIZATION-GENERAL u1)
(define-constant SPECIALIZATION-CARDIOLOGY u2)
(define-constant SPECIALIZATION-DERMATOLOGY u3)
(define-constant SPECIALIZATION-NEUROLOGY u4)
(define-constant SPECIALIZATION-ORTHOPEDICS u5)
(define-constant SPECIALIZATION-PEDIATRICS u6)
(define-constant SPECIALIZATION-EMERGENCY u7)
(define-constant SPECIALIZATION-SURGERY u8)

;; RATING CONSTANTS
(define-constant MIN-RATING u1)
(define-constant MAX-RATING u5)
(define-constant RATING-SCALE u100) ;; For decimal precision

;; DATA VARIABLES
(define-data-var contract-owner principal tx-sender)
(define-data-var next-clinic-id uint u1)
(define-data-var next-service-id uint u1)
(define-data-var total-clinics uint u0)
(define-data-var total-services uint u0)
(define-data-var verification-required bool true)

;; CLINIC REGISTRY
(define-map clinics
  { clinic-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    address: (string-ascii 200),
    phone: (string-ascii 20),
    email: (string-ascii 100),
    license-number: (string-ascii 50),
    specializations: (list 10 uint),
    status: uint,
    rating: uint,
    total-ratings: uint,
    services-count: uint,
    verified-at: uint,
    created-at: uint,
    updated-at: uint
  }
)

;; CLINIC SERVICES
(define-map clinic-services
  { clinic-id: uint, service-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 300),
    category: (string-ascii 50),
    base-price: uint,
    estimated-duration: uint,
    requirements: (string-ascii 200),
    available-slots: uint,
    active: bool,
    created-at: uint
  }
)

;; PROVIDER CREDENTIALS
(define-map provider-credentials
  { clinic-id: uint }
  {
    medical-license: (string-ascii 50),
    board-certifications: (list 5 (string-ascii 50)),
    insurance-accepted: (list 10 (string-ascii 50)),
    accreditations: (list 5 (string-ascii 100)),
    years-experience: uint,
    verified-credentials: bool,
    verification-date: uint
  }
)

;; CLINIC RATINGS AND REVIEWS
(define-map clinic-ratings
  { clinic-id: uint, patient: principal }
  {
    rating: uint,
    review: (string-ascii 500),
    service-quality: uint,
    communication: uint,
    cleanliness: uint,
    wait-time: uint,
    created-at: uint
  }
)

;; AVAILABILITY SCHEDULE
(define-map clinic-availability
  { clinic-id: uint, day-of-week: uint }
  {
    open-time: uint,
    close-time: uint,
    available-slots: uint,
    booked-slots: uint,
    emergency-available: bool
  }
)

;; CLINIC STATISTICS
(define-map clinic-stats
  { clinic-id: uint }
  {
    total-appointments: uint,
    completed-treatments: uint,
    cancelled-appointments: uint,
    average-rating: uint,
    total-revenue: uint,
    active-since: uint
  }
)

;; SERVICE CATEGORIES
(define-map service-categories
  { category-id: uint }
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    active: bool
  }
)

;; REGISTER NEW CLINIC
(define-public (register-clinic (name (string-ascii 100)) (description (string-ascii 500)) 
                               (address (string-ascii 200)) (phone (string-ascii 20))
                               (email (string-ascii 100)) (license-number (string-ascii 50))
                               (specializations (list 10 uint)))
  (let
    (
      (clinic-id (var-get next-clinic-id))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate specializations
    (asserts! (> (len specializations) u0) ERR-INVALID-SPECIALIZATION)
    (asserts! (< (len name) u100) ERR-INVALID-DATA)
    
    ;; Create clinic record
    (map-set clinics
      { clinic-id: clinic-id }
      {
        owner: tx-sender,
        name: name,
        description: description,
        address: address,
        phone: phone,
        email: email,
        license-number: license-number,
        specializations: specializations,
        status: (if (var-get verification-required) STATUS-PENDING STATUS-VERIFIED),
        rating: u0,
        total-ratings: u0,
        services-count: u0,
        verified-at: u0,
        created-at: current-time,
        updated-at: current-time
      }
    )
    
    ;; Initialize clinic statistics
    (map-set clinic-stats
      { clinic-id: clinic-id }
      {
        total-appointments: u0,
        completed-treatments: u0,
        cancelled-appointments: u0,
        average-rating: u0,
        total-revenue: u0,
        active-since: current-time
      }
    )
    
    ;; Update counters
    (var-set next-clinic-id (+ clinic-id u1))
    (var-set total-clinics (+ (var-get total-clinics) u1))
    
    ;; Log event
    (print { event: "clinic-registered", clinic-id: clinic-id, owner: tx-sender, name: name })
    (ok clinic-id)
  )
)

;; ADD SERVICE TO CLINIC
(define-public (add-service (clinic-id uint) (name (string-ascii 100)) (description (string-ascii 300))
                           (category (string-ascii 50)) (base-price uint) (duration uint)
                           (requirements (string-ascii 200)) (available-slots uint))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
      (service-id (var-get next-service-id))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate ownership
    (asserts! (is-eq tx-sender (get owner clinic-data)) ERR-NOT-AUTHORIZED)
    (asserts! (>= base-price u0) ERR-INVALID-DATA)
    
    ;; Add service
    (map-set clinic-services
      { clinic-id: clinic-id, service-id: service-id }
      {
        name: name,
        description: description,
        category: category,
        base-price: base-price,
        estimated-duration: duration,
        requirements: requirements,
        available-slots: available-slots,
        active: true,
        created-at: current-time
      }
    )
    
    ;; Update clinic services count
    (map-set clinics
      { clinic-id: clinic-id }
      (merge clinic-data {
        services-count: (+ (get services-count clinic-data) u1),
        updated-at: current-time
      })
    )
    
    ;; Update counters
    (var-set next-service-id (+ service-id u1))
    (var-set total-services (+ (var-get total-services) u1))
    
    (print { event: "service-added", clinic-id: clinic-id, service-id: service-id, name: name })
    (ok service-id)
  )
)

;; UPDATE CLINIC INFORMATION
(define-public (update-clinic-info (clinic-id uint) (name (string-ascii 100)) 
                                  (description (string-ascii 500)) (phone (string-ascii 20))
                                  (email (string-ascii 100)))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate ownership
    (asserts! (is-eq tx-sender (get owner clinic-data)) ERR-NOT-AUTHORIZED)
    
    ;; Update clinic information
    (map-set clinics
      { clinic-id: clinic-id }
      (merge clinic-data {
        name: name,
        description: description,
        phone: phone,
        email: email,
        updated-at: current-time
      })
    )
    
    (print { event: "clinic-info-updated", clinic-id: clinic-id })
    (ok true)
  )
)

;; SET CLINIC AVAILABILITY
(define-public (set-availability (clinic-id uint) (day-of-week uint) (open-time uint) 
                                (close-time uint) (available-slots uint) (emergency-available bool))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
    )
    ;; Validate ownership and data
    (asserts! (is-eq tx-sender (get owner clinic-data)) ERR-NOT-AUTHORIZED)
    (asserts! (and (<= day-of-week u6) (>= day-of-week u0)) ERR-INVALID-DATA)
    (asserts! (< open-time close-time) ERR-INVALID-DATA)
    
    ;; Set availability
    (map-set clinic-availability
      { clinic-id: clinic-id, day-of-week: day-of-week }
      {
        open-time: open-time,
        close-time: close-time,
        available-slots: available-slots,
        booked-slots: u0,
        emergency-available: emergency-available
      }
    )
    
    (print { event: "availability-updated", clinic-id: clinic-id, day: day-of-week })
    (ok true)
  )
)

;; SUBMIT PROVIDER CREDENTIALS
(define-public (submit-credentials (clinic-id uint) (medical-license (string-ascii 50))
                                  (certifications (list 5 (string-ascii 50)))
                                  (insurance (list 10 (string-ascii 50)))
                                  (accreditations (list 5 (string-ascii 100)))
                                  (years-experience uint))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate ownership
    (asserts! (is-eq tx-sender (get owner clinic-data)) ERR-NOT-AUTHORIZED)
    
    ;; Submit credentials
    (map-set provider-credentials
      { clinic-id: clinic-id }
      {
        medical-license: medical-license,
        board-certifications: certifications,
        insurance-accepted: insurance,
        accreditations: accreditations,
        years-experience: years-experience,
        verified-credentials: false,
        verification-date: current-time
      }
    )
    
    (print { event: "credentials-submitted", clinic-id: clinic-id })
    (ok true)
  )
)

;; RATE CLINIC (by patients)
(define-public (rate-clinic (clinic-id uint) (rating uint) (review (string-ascii 500))
                           (service-quality uint) (communication uint) (cleanliness uint) (wait-time uint))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (existing-rating (map-get? clinic-ratings { clinic-id: clinic-id, patient: tx-sender }))
    )
    ;; Validate rating values
    (asserts! (and (>= rating MIN-RATING) (<= rating MAX-RATING)) ERR-INVALID-DATA)
    (asserts! (and (>= service-quality MIN-RATING) (<= service-quality MAX-RATING)) ERR-INVALID-DATA)
    (asserts! (is-none existing-rating) ERR-ALREADY-RATED)
    
    ;; Submit rating
    (map-set clinic-ratings
      { clinic-id: clinic-id, patient: tx-sender }
      {
        rating: rating,
        review: review,
        service-quality: service-quality,
        communication: communication,
        cleanliness: cleanliness,
        wait-time: wait-time,
        created-at: current-time
      }
    )
    
    ;; Update clinic rating statistics
    (let
      (
        (new-total-ratings (+ (get total-ratings clinic-data) u1))
        (current-rating-sum (* (get rating clinic-data) (get total-ratings clinic-data)))
        (new-rating-average (/ (+ current-rating-sum rating) new-total-ratings))
      )
      (map-set clinics
        { clinic-id: clinic-id }
        (merge clinic-data {
          rating: new-rating-average,
          total-ratings: new-total-ratings,
          updated-at: current-time
        })
      )
    )
    
    (print { event: "clinic-rated", clinic-id: clinic-id, patient: tx-sender, rating: rating })
    (ok true)
  )
)

;; UPDATE SERVICE AVAILABILITY
(define-public (update-service-availability (clinic-id uint) (service-id uint) (available-slots uint))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
      (service-data (unwrap! (map-get? clinic-services { clinic-id: clinic-id, service-id: service-id }) ERR-SERVICE-NOT-FOUND))
    )
    ;; Validate ownership
    (asserts! (is-eq tx-sender (get owner clinic-data)) ERR-NOT-AUTHORIZED)
    
    ;; Update availability
    (map-set clinic-services
      { clinic-id: clinic-id, service-id: service-id }
      (merge service-data { available-slots: available-slots })
    )
    
    (print { event: "service-availability-updated", clinic-id: clinic-id, service-id: service-id, slots: available-slots })
    (ok true)
  )
)

;; READ-ONLY FUNCTIONS

;; GET CLINIC DETAILS
(define-read-only (get-clinic (clinic-id uint))
  (map-get? clinics { clinic-id: clinic-id })
)

;; GET CLINIC SERVICE
(define-read-only (get-clinic-service (clinic-id uint) (service-id uint))
  (map-get? clinic-services { clinic-id: clinic-id, service-id: service-id })
)

;; GET CLINIC CREDENTIALS
(define-read-only (get-clinic-credentials (clinic-id uint))
  (map-get? provider-credentials { clinic-id: clinic-id })
)

;; GET CLINIC AVAILABILITY
(define-read-only (get-clinic-availability (clinic-id uint) (day-of-week uint))
  (map-get? clinic-availability { clinic-id: clinic-id, day-of-week: day-of-week })
)

;; GET CLINIC STATISTICS
(define-read-only (get-clinic-stats (clinic-id uint))
  (map-get? clinic-stats { clinic-id: clinic-id })
)

;; GET CLINIC RATING
(define-read-only (get-clinic-rating (clinic-id uint) (patient principal))
  (map-get? clinic-ratings { clinic-id: clinic-id, patient: patient })
)

;; SEARCH CLINICS BY SPECIALIZATION
(define-read-only (search-clinics-by-specialization (specialization uint))
  ;; This would need proper indexing in production
  (ok true)
)

;; GET VERIFIED CLINICS
(define-read-only (get-verified-clinics)
  ;; This would need proper indexing in production
  (ok true)
)

;; GET PLATFORM STATISTICS
(define-read-only (get-platform-stats)
  {
    total-clinics: (var-get total-clinics),
    total-services: (var-get total-services),
    next-clinic-id: (var-get next-clinic-id),
    next-service-id: (var-get next-service-id)
  }
)

;; CHECK CLINIC STATUS
(define-read-only (is-clinic-verified (clinic-id uint))
  (match (map-get? clinics { clinic-id: clinic-id })
    clinic-data (is-eq (get status clinic-data) STATUS-VERIFIED)
    false
  )
)

;; ADMIN FUNCTIONS (Owner only)

;; VERIFY CLINIC
(define-public (verify-clinic (clinic-id uint))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Only contract owner can verify
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    ;; Update verification status
    (map-set clinics
      { clinic-id: clinic-id }
      (merge clinic-data {
        status: STATUS-VERIFIED,
        verified-at: current-time,
        updated-at: current-time
      })
    )
    
    ;; Update credentials verification
    (match (map-get? provider-credentials { clinic-id: clinic-id })
      creds (map-set provider-credentials
               { clinic-id: clinic-id }
               (merge creds { verified-credentials: true, verification-date: current-time })
             )
      false
    )
    
    (print { event: "clinic-verified", clinic-id: clinic-id })
    (ok true)
  )
)

;; SUSPEND CLINIC
(define-public (suspend-clinic (clinic-id uint) (reason (string-ascii 200)))
  (let
    (
      (clinic-data (unwrap! (map-get? clinics { clinic-id: clinic-id }) ERR-CLINIC-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Only contract owner can suspend
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    ;; Update to suspended status
    (map-set clinics
      { clinic-id: clinic-id }
      (merge clinic-data {
        status: STATUS-SUSPENDED,
        updated-at: current-time
      })
    )
    
    (print { event: "clinic-suspended", clinic-id: clinic-id, reason: reason })
    (ok true)
  )
)

;; SET VERIFICATION REQUIREMENT
(define-public (set-verification-requirement (required bool))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (var-set verification-required required)
    (print { event: "verification-requirement-updated", required: required })
    (ok true)
  )
)
