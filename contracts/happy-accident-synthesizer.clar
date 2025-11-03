;; happy-accident-synthesizer
;; Seeds meetings and routes to maximize useful chance encounters

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-already-registered (err u105))
(define-constant err-full-capacity (err u106))
(define-constant err-invalid-status (err u107))

;; Data Variables
(define-data-var next-encounter-id uint u1)
(define-data-var next-participant-id uint u1)
(define-data-var platform-active bool true)
(define-data-var min-reputation-score uint u50)
(define-data-var max-participants-per-encounter uint u10)

;; Data Maps
(define-map encounters
  { encounter-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    location: (string-ascii 100),
    scheduled-time: uint,
    max-participants: uint,
    current-participants: uint,
    status: (string-ascii 20),
    success-score: uint,
    created-at: uint
  }
)

(define-map participants
  { participant-id: uint }
  {
    user: principal,
    reputation-score: uint,
    total-encounters: uint,
    successful-encounters: uint,
    joined-at: uint,
    active: bool
  }
)

(define-map user-to-participant
  { user: principal }
  { participant-id: uint }
)

(define-map encounter-participants
  { encounter-id: uint, participant-id: uint }
  {
    joined-at: uint,
    checked-in: bool,
    feedback-score: uint
  }
)

(define-map participant-encounters
  { participant-id: uint, encounter-id: uint }
  { registered: bool }
)

;; Private Functions
(define-private (is-platform-active)
  (var-get platform-active)
)

(define-private (calculate-success-rate (successful uint) (total uint))
  (if (is-eq total u0)
    u0
    (/ (* successful u100) total)
  )
)

;; Read-Only Functions
(define-read-only (get-encounter (encounter-id uint))
  (map-get? encounters { encounter-id: encounter-id })
)

(define-read-only (get-participant (participant-id uint))
  (map-get? participants { participant-id: participant-id })
)

(define-read-only (get-participant-by-user (user principal))
  (match (map-get? user-to-participant { user: user })
    entry (map-get? participants { participant-id: (get participant-id entry) })
    none
  )
)

(define-read-only (get-encounter-participant (encounter-id uint) (participant-id uint))
  (map-get? encounter-participants 
    { encounter-id: encounter-id, participant-id: participant-id }
  )
)

(define-read-only (is-participant-registered (participant-id uint) (encounter-id uint))
  (default-to false
    (get registered (map-get? participant-encounters 
      { participant-id: participant-id, encounter-id: encounter-id }
    ))
  )
)

(define-read-only (get-platform-stats)
  {
    total-encounters: (- (var-get next-encounter-id) u1),
    total-participants: (- (var-get next-participant-id) u1),
    platform-active: (var-get platform-active),
    min-reputation: (var-get min-reputation-score)
  }
)

(define-read-only (calculate-participant-success-rate (participant-id uint))
  (match (get-participant participant-id)
    participant-data
      (ok (calculate-success-rate 
        (get successful-encounters participant-data)
        (get total-encounters participant-data)
      ))
    err-not-found
  )
)

;; Public Functions
(define-public (register-participant)
  (let
    (
      (caller tx-sender)
      (participant-id (var-get next-participant-id))
    )
    (asserts! (is-platform-active) err-invalid-status)
    (asserts! (is-none (map-get? user-to-participant { user: caller })) err-already-registered)
    
    (map-set participants
      { participant-id: participant-id }
      {
        user: caller,
        reputation-score: u100,
        total-encounters: u0,
        successful-encounters: u0,
        joined-at: stacks-block-height,
        active: true
      }
    )
    
    (map-set user-to-participant
      { user: caller }
      { participant-id: participant-id }
    )
    
    (var-set next-participant-id (+ participant-id u1))
    (ok participant-id)
  )
)

(define-public (create-encounter 
  (title (string-ascii 100))
  (location (string-ascii 100))
  (scheduled-time uint)
  (max-participants uint)
)
  (let
    (
      (encounter-id (var-get next-encounter-id))
      (caller tx-sender)
    )
    (asserts! (is-platform-active) err-invalid-status)
    (asserts! (is-some (map-get? user-to-participant { user: caller })) err-unauthorized)
    (asserts! (> max-participants u0) err-invalid-input)
    (asserts! (<= max-participants (var-get max-participants-per-encounter)) err-invalid-input)
    (asserts! (> scheduled-time stacks-block-height) err-invalid-input)
    
    (map-set encounters
      { encounter-id: encounter-id }
      {
        creator: caller,
        title: title,
        location: location,
        scheduled-time: scheduled-time,
        max-participants: max-participants,
        current-participants: u0,
        status: "active",
        success-score: u0,
        created-at: stacks-block-height
      }
    )
    
    (var-set next-encounter-id (+ encounter-id u1))
    (ok encounter-id)
  )
)

(define-public (register-for-encounter (encounter-id uint))
  (let
    (
      (caller tx-sender)
      (participant-record (map-get? user-to-participant { user: caller }))
      (encounter (unwrap! (get-encounter encounter-id) err-not-found))
    )
    (asserts! (is-platform-active) err-invalid-status)
    (asserts! (is-some participant-record) err-unauthorized)
    
    (let
      (
        (participant-id (get participant-id (unwrap-panic participant-record)))
        (participant-data (unwrap! (get-participant participant-id) err-not-found))
      )
      (asserts! (get active participant-data) err-unauthorized)
      (asserts! (>= (get reputation-score participant-data) (var-get min-reputation-score)) err-unauthorized)
      (asserts! (not (is-participant-registered participant-id encounter-id)) err-already-registered)
      (asserts! (< (get current-participants encounter) (get max-participants encounter)) err-full-capacity)
      (asserts! (is-eq (get status encounter) "active") err-invalid-status)
      
      (map-set encounter-participants
        { encounter-id: encounter-id, participant-id: participant-id }
        {
          joined-at: stacks-block-height,
          checked-in: false,
          feedback-score: u0
        }
      )
      
      (map-set participant-encounters
        { participant-id: participant-id, encounter-id: encounter-id }
        { registered: true }
      )
      
      (map-set encounters
        { encounter-id: encounter-id }
        (merge encounter { current-participants: (+ (get current-participants encounter) u1) })
      )
      
      (ok true)
    )
  )
)

(define-public (check-in-encounter (encounter-id uint))
  (let
    (
      (caller tx-sender)
      (participant-record (map-get? user-to-participant { user: caller }))
      (encounter (unwrap! (get-encounter encounter-id) err-not-found))
    )
    (asserts! (is-some participant-record) err-unauthorized)
    
    (let
      (
        (participant-id (get participant-id (unwrap-panic participant-record)))
        (registration (unwrap! 
          (get-encounter-participant encounter-id participant-id) 
          err-not-found
        ))
      )
      (asserts! (is-eq (get status encounter) "active") err-invalid-status)
      (asserts! (not (get checked-in registration)) err-already-exists)
      
      (map-set encounter-participants
        { encounter-id: encounter-id, participant-id: participant-id }
        (merge registration { checked-in: true })
      )
      
      (ok true)
    )
  )
)

(define-public (submit-feedback (encounter-id uint) (score uint))
  (let
    (
      (caller tx-sender)
      (participant-record (map-get? user-to-participant { user: caller }))
    )
    (asserts! (is-some participant-record) err-unauthorized)
    (asserts! (<= score u100) err-invalid-input)
    
    (let
      (
        (participant-id (get participant-id (unwrap-panic participant-record)))
        (registration (unwrap! 
          (get-encounter-participant encounter-id participant-id) 
          err-not-found
        ))
      )
      (asserts! (get checked-in registration) err-unauthorized)
      
      (map-set encounter-participants
        { encounter-id: encounter-id, participant-id: participant-id }
        (merge registration { feedback-score: score })
      )
      
      (ok true)
    )
  )
)

(define-public (complete-encounter (encounter-id uint) (success-score uint))
  (let
    (
      (encounter (unwrap! (get-encounter encounter-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator encounter)) err-owner-only)
    (asserts! (is-eq (get status encounter) "active") err-invalid-status)
    (asserts! (<= success-score u100) err-invalid-input)
    
    (map-set encounters
      { encounter-id: encounter-id }
      (merge encounter { 
        status: "completed",
        success-score: success-score
      })
    )
    
    (ok true)
  )
)

(define-public (update-participant-reputation (participant-id uint) (new-score uint))
  (let
    (
      (participant (unwrap! (get-participant participant-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-score u100) err-invalid-input)
    
    (map-set participants
      { participant-id: participant-id }
      (merge participant { reputation-score: new-score })
    )
    
    (ok true)
  )
)

(define-public (toggle-platform-status)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set platform-active (not (var-get platform-active)))
    (ok (var-get platform-active))
  )
)

