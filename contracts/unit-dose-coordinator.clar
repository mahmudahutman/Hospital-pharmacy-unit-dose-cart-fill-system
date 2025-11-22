;; Unit Dose Coordinator Contract
;; Manages medication cart filling, patient-specific dose preparation, and cart exchange coordination

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-verified (err u104))
(define-constant err-not-verified (err u105))
(define-constant err-invalid-input (err u106))
(define-constant err-cart-not-empty (err u107))

;; Cart status constants
(define-constant status-pending u1)
(define-constant status-filling u2)
(define-constant status-verified u3)
(define-constant status-delivered u4)
(define-constant status-cancelled u5)

;; Data Variables
(define-data-var cart-nonce uint u0)
(define-data-var dose-nonce uint u0)
(define-data-var availability-nonce uint u0)

;; Data Maps

;; Cart management - tracks medication carts by ID
(define-map carts
  { cart-id: uint }
  {
    unit-name: (string-ascii 50),
    fill-date: uint,
    exchange-time: uint,
    status: uint,
    created-by: principal,
    verified-by: (optional principal),
    verified-at: (optional uint),
    delivered-at: (optional uint),
    dose-count: uint,
    notes: (string-utf8 200)
  }
)

;; Dose preparation records - individual medication doses
(define-map doses
  { dose-id: uint }
  {
    cart-id: uint,
    patient-id: (string-ascii 20),
    medication-name: (string-ascii 100),
    strength: (string-ascii 20),
    quantity: uint,
    prepared-by: principal,
    prepared-at: uint,
    special-instructions: (string-utf8 150)
  }
)

;; Medication availability tracking
(define-map medication-availability
  { medication-id: uint }
  {
    medication-name: (string-ascii 100),
    is-available: bool,
    stock-level: uint,
    last-updated: uint,
    updated-by: principal
  }
)

;; Cart to unit mapping for quick lookups
(define-map unit-active-carts
  { unit-name: (string-ascii 50) }
  { cart-ids: (list 50 uint) }
)

;; Pharmacist activity tracking
(define-map pharmacist-stats
  { pharmacist: principal }
  {
    carts-created: uint,
    doses-prepared: uint,
    carts-verified: uint,
    last-activity: uint
  }
)

;; Read-only functions

;; Get cart details by ID
(define-read-only (get-cart (cart-id uint))
  (map-get? carts { cart-id: cart-id })
)

;; Get dose details by ID
(define-read-only (get-dose (dose-id uint))
  (map-get? doses { dose-id: dose-id })
)

;; Get medication availability
(define-read-only (get-medication-availability (medication-id uint))
  (map-get? medication-availability { medication-id: medication-id })
)

;; Get active carts for a unit
(define-read-only (get-unit-carts (unit-name (string-ascii 50)))
  (default-to 
    { cart-ids: (list) }
    (map-get? unit-active-carts { unit-name: unit-name })
  )
)

;; Get pharmacist statistics
(define-read-only (get-pharmacist-stats (pharmacist principal))
  (default-to
    { carts-created: u0, doses-prepared: u0, carts-verified: u0, last-activity: u0 }
    (map-get? pharmacist-stats { pharmacist: pharmacist })
  )
)

;; Get current cart nonce
(define-read-only (get-cart-nonce)
  (var-get cart-nonce)
)

;; Get current dose nonce
(define-read-only (get-dose-nonce)
  (var-get dose-nonce)
)

;; Check if cart is verified
(define-read-only (is-cart-verified (cart-id uint))
  (match (get-cart cart-id)
    cart-data (is-eq (get status cart-data) status-verified)
    false
  )
)

;; Public functions

;; Create a new medication cart
(define-public (create-cart 
  (unit-name (string-ascii 50))
  (fill-date uint)
  (exchange-time uint)
  (notes (string-utf8 200))
  )
  (let
    (
      (new-cart-id (+ (var-get cart-nonce) u1))
      (current-stats (get-pharmacist-stats tx-sender))
    )
    ;; Validate inputs
    (asserts! (> (len unit-name) u0) err-invalid-input)
    (asserts! (> exchange-time fill-date) err-invalid-input)
    
    ;; Create cart record
    (map-set carts
      { cart-id: new-cart-id }
      {
        unit-name: unit-name,
        fill-date: fill-date,
        exchange-time: exchange-time,
        status: status-pending,
        created-by: tx-sender,
        verified-by: none,
        verified-at: none,
        delivered-at: none,
        dose-count: u0,
        notes: notes
      }
    )
    
    ;; Update cart nonce
    (var-set cart-nonce new-cart-id)
    
    ;; Update pharmacist stats
    (map-set pharmacist-stats
      { pharmacist: tx-sender }
      {
        carts-created: (+ (get carts-created current-stats) u1),
        doses-prepared: (get doses-prepared current-stats),
        carts-verified: (get carts-verified current-stats),
        last-activity: block-height
      }
    )
    
    (ok new-cart-id)
  )
)

;; Prepare and record a dose for a cart
(define-public (prepare-dose
  (cart-id uint)
  (patient-id (string-ascii 20))
  (medication-name (string-ascii 100))
  (strength (string-ascii 20))
  (quantity uint)
  (special-instructions (string-utf8 150))
  )
  (let
    (
      (cart-data (unwrap! (get-cart cart-id) err-not-found))
      (new-dose-id (+ (var-get dose-nonce) u1))
      (current-stats (get-pharmacist-stats tx-sender))
    )
    ;; Validate cart exists and is in correct status
    (asserts! (or (is-eq (get status cart-data) status-pending) 
                  (is-eq (get status cart-data) status-filling)) 
              err-invalid-status)
    (asserts! (> quantity u0) err-invalid-input)
    (asserts! (> (len patient-id) u0) err-invalid-input)
    (asserts! (> (len medication-name) u0) err-invalid-input)
    
    ;; Create dose record
    (map-set doses
      { dose-id: new-dose-id }
      {
        cart-id: cart-id,
        patient-id: patient-id,
        medication-name: medication-name,
        strength: strength,
        quantity: quantity,
        prepared-by: tx-sender,
        prepared-at: block-height,
        special-instructions: special-instructions
      }
    )
    
    ;; Update cart status to filling and increment dose count
    (map-set carts
      { cart-id: cart-id }
      (merge cart-data {
        status: status-filling,
        dose-count: (+ (get dose-count cart-data) u1)
      })
    )
    
    ;; Update dose nonce
    (var-set dose-nonce new-dose-id)
    
    ;; Update pharmacist stats
    (map-set pharmacist-stats
      { pharmacist: tx-sender }
      {
        carts-created: (get carts-created current-stats),
        doses-prepared: (+ (get doses-prepared current-stats) u1),
        carts-verified: (get carts-verified current-stats),
        last-activity: block-height
      }
    )
    
    (ok new-dose-id)
  )
)

;; Verify cart accuracy before exchange
(define-public (verify-cart (cart-id uint))
  (let
    (
      (cart-data (unwrap! (get-cart cart-id) err-not-found))
      (current-stats (get-pharmacist-stats tx-sender))
    )
    ;; Validate cart status
    (asserts! (is-eq (get status cart-data) status-filling) err-invalid-status)
    (asserts! (> (get dose-count cart-data) u0) err-cart-not-empty)
    
    ;; Update cart to verified status
    (map-set carts
      { cart-id: cart-id }
      (merge cart-data {
        status: status-verified,
        verified-by: (some tx-sender),
        verified-at: (some block-height)
      })
    )
    
    ;; Update pharmacist stats
    (map-set pharmacist-stats
      { pharmacist: tx-sender }
      {
        carts-created: (get carts-created current-stats),
        doses-prepared: (get doses-prepared current-stats),
        carts-verified: (+ (get carts-verified current-stats) u1),
        last-activity: block-height
      }
    )
    
    (ok true)
  )
)

;; Mark cart as delivered
(define-public (deliver-cart (cart-id uint))
  (let
    (
      (cart-data (unwrap! (get-cart cart-id) err-not-found))
    )
    ;; Only verified carts can be delivered
    (asserts! (is-eq (get status cart-data) status-verified) err-not-verified)
    
    ;; Update cart to delivered status
    (map-set carts
      { cart-id: cart-id }
      (merge cart-data {
        status: status-delivered,
        delivered-at: (some block-height)
      })
    )
    
    (ok true)
  )
)

;; Update medication availability status
(define-public (update-medication-availability
  (medication-id uint)
  (medication-name (string-ascii 100))
  (is-available bool)
  (stock-level uint)
  )
  (begin
    (asserts! (> (len medication-name) u0) err-invalid-input)
    
    (map-set medication-availability
      { medication-id: medication-id }
      {
        medication-name: medication-name,
        is-available: is-available,
        stock-level: stock-level,
        last-updated: block-height,
        updated-by: tx-sender
      }
    )
    
    ;; Update availability nonce if new medication
    (if (> medication-id (var-get availability-nonce))
      (var-set availability-nonce medication-id)
      true
    )
    
    (ok true)
  )
)

;; Cancel a cart (owner only)
(define-public (cancel-cart (cart-id uint))
  (let
    (
      (cart-data (unwrap! (get-cart cart-id) err-not-found))
    )
    ;; Only owner or cart creator can cancel
    (asserts! (or (is-eq tx-sender contract-owner) 
                  (is-eq tx-sender (get created-by cart-data)))
              err-unauthorized)
    
    ;; Can only cancel pending or filling carts
    (asserts! (or (is-eq (get status cart-data) status-pending)
                  (is-eq (get status cart-data) status-filling))
              err-invalid-status)
    
    ;; Update cart status
    (map-set carts
      { cart-id: cart-id }
      (merge cart-data { status: status-cancelled })
    )
    
    (ok true)
  )
)

;; Update cart notes
(define-public (update-cart-notes (cart-id uint) (notes (string-utf8 200)))
  (let
    (
      (cart-data (unwrap! (get-cart cart-id) err-not-found))
    )
    ;; Only cart creator can update notes
    (asserts! (is-eq tx-sender (get created-by cart-data)) err-unauthorized)
    
    ;; Update notes
    (map-set carts
      { cart-id: cart-id }
      (merge cart-data { notes: notes })
    )
    
    (ok true)
  )
)

;; Emergency override - owner only
(define-public (emergency-override-cart-status (cart-id uint) (new-status uint))
  (let
    (
      (cart-data (unwrap! (get-cart cart-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-status status-cancelled) err-invalid-input)
    
    (map-set carts
      { cart-id: cart-id }
      (merge cart-data { status: new-status })
    )
    
    (ok true)
  )
)


;; title: unit-dose-coordinator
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

