;; opportunity-window-detector
;; Detects low-friction moments and inserts timely nudges

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-window-expired (err u204))
(define-constant err-already-triggered (err u205))
(define-constant err-threshold-not-met (err u206))

;; Data Variables
(define-data-var next-window-id uint u1)
(define-data-var next-pattern-id uint u1)
(define-data-var next-nudge-id uint u1)
(define-data-var min-friction-score uint u30)
(define-data-var detection-enabled bool true)
(define-data-var default-window-duration uint u100)

;; Data Maps
(define-map opportunity-windows
  { window-id: uint }
  {
    user: principal,
    context: (string-ascii 100),
    friction-score: uint,
    quality-score: uint,
    detected-at: uint,
    expires-at: uint,
    status: (string-ascii 20),
    pattern-id: uint
  }
)

(define-map temporal-patterns
  { pattern-id: uint }
  {
    user: principal,
    pattern-type: (string-ascii 50),
    frequency: uint,
    success-rate: uint,
    total-occurrences: uint,
    last-occurrence: uint,
    confidence: uint,
    active: bool
  }
)

(define-map nudges
  { nudge-id: uint }
  {
    window-id: uint,
    user: principal,
    message: (string-ascii 200),
    priority: uint,
    triggered-at: uint,
    status: (string-ascii 20),
    response: (string-ascii 20)
  }
)

(define-map user-windows
  { user: principal, window-id: uint }
  { exists: bool }
)

(define-map window-nudges
  { window-id: uint, nudge-id: uint }
  { linked: bool }
)

(define-map pattern-history
  { user: principal, pattern-id: uint }
  {
    recorded-at: uint,
    valid: bool
  }
)

;; Private Functions
(define-private (is-detection-enabled)
  (var-get detection-enabled)
)

(define-private (calculate-window-quality (friction uint) (confidence uint))
  (if (is-eq friction u0)
    u0
    (/ (* (- u100 friction) confidence) u100)
  )
)

(define-private (is-window-valid (expires-at uint))
  (> expires-at stacks-block-height)
)

;; Read-Only Functions
(define-read-only (get-window (window-id uint))
  (map-get? opportunity-windows { window-id: window-id })
)

(define-read-only (get-pattern (pattern-id uint))
  (map-get? temporal-patterns { pattern-id: pattern-id })
)

(define-read-only (get-nudge (nudge-id uint))
  (map-get? nudges { nudge-id: nudge-id })
)

(define-read-only (get-user-pattern-history (user principal) (pattern-id uint))
  (map-get? pattern-history { user: user, pattern-id: pattern-id })
)

(define-read-only (is-window-active (window-id uint))
  (match (get-window window-id)
    window-data
      (and
        (is-eq (get status window-data) "active")
        (is-window-valid (get expires-at window-data))
      )
    false
  )
)

(define-read-only (get-detector-stats)
  {
    total-windows: (- (var-get next-window-id) u1),
    total-patterns: (- (var-get next-pattern-id) u1),
    total-nudges: (- (var-get next-nudge-id) u1),
    detection-enabled: (var-get detection-enabled),
    min-friction-score: (var-get min-friction-score)
  }
)

(define-read-only (calculate-pattern-reliability (pattern-id uint))
  (match (get-pattern pattern-id)
    pattern-data
      (ok {
        success-rate: (get success-rate pattern-data),
        confidence: (get confidence pattern-data),
        reliability: (/ (+ (get success-rate pattern-data) (get confidence pattern-data)) u2)
      })
    err-not-found
  )
)

;; Public Functions
(define-public (register-pattern
  (pattern-type (string-ascii 50))
  (frequency uint)
)
  (let
    (
      (pattern-id (var-get next-pattern-id))
      (caller tx-sender)
    )
    (asserts! (is-detection-enabled) err-unauthorized)
    (asserts! (> frequency u0) err-invalid-input)
    
    (map-set temporal-patterns
      { pattern-id: pattern-id }
      {
        user: caller,
        pattern-type: pattern-type,
        frequency: frequency,
        success-rate: u50,
        total-occurrences: u0,
        last-occurrence: stacks-block-height,
        confidence: u50,
        active: true
      }
    )
    
    (map-set pattern-history
      { user: caller, pattern-id: pattern-id }
      {
        recorded-at: stacks-block-height,
        valid: true
      }
    )
    
    (var-set next-pattern-id (+ pattern-id u1))
    (ok pattern-id)
  )
)

(define-public (detect-window
  (context (string-ascii 100))
  (friction-score uint)
  (pattern-id uint)
)
  (let
    (
      (window-id (var-get next-window-id))
      (caller tx-sender)
      (pattern (unwrap! (get-pattern pattern-id) err-not-found))
    )
    (asserts! (is-detection-enabled) err-unauthorized)
    (asserts! (<= friction-score u100) err-invalid-input)
    (asserts! (<= friction-score (var-get min-friction-score)) err-threshold-not-met)
    (asserts! (is-eq caller (get user pattern)) err-unauthorized)
    (asserts! (get active pattern) err-unauthorized)
    
    (let
      (
        (quality (calculate-window-quality friction-score (get confidence pattern)))
        (expires-at (+ stacks-block-height (var-get default-window-duration)))
      )
      (map-set opportunity-windows
        { window-id: window-id }
        {
          user: caller,
          context: context,
          friction-score: friction-score,
          quality-score: quality,
          detected-at: stacks-block-height,
          expires-at: expires-at,
          status: "active",
          pattern-id: pattern-id
        }
      )
      
      (map-set user-windows
        { user: caller, window-id: window-id }
        { exists: true }
      )
      
      (map-set temporal-patterns
        { pattern-id: pattern-id }
        (merge pattern {
          total-occurrences: (+ (get total-occurrences pattern) u1),
          last-occurrence: stacks-block-height
        })
      )
      
      (var-set next-window-id (+ window-id u1))
      (ok window-id)
    )
  )
)

(define-public (trigger-nudge
  (window-id uint)
  (message (string-ascii 200))
  (priority uint)
)
  (let
    (
      (nudge-id (var-get next-nudge-id))
      (window (unwrap! (get-window window-id) err-not-found))
      (caller tx-sender)
    )
    (asserts! (is-eq caller (get user window)) err-unauthorized)
    (asserts! (is-window-active window-id) err-window-expired)
    (asserts! (<= priority u10) err-invalid-input)
    
    (map-set nudges
      { nudge-id: nudge-id }
      {
        window-id: window-id,
        user: caller,
        message: message,
        priority: priority,
        triggered-at: stacks-block-height,
        status: "pending",
        response: "none"
      }
    )
    
    (map-set window-nudges
      { window-id: window-id, nudge-id: nudge-id }
      { linked: true }
    )
    
    (var-set next-nudge-id (+ nudge-id u1))
    (ok nudge-id)
  )
)

(define-public (respond-to-nudge
  (nudge-id uint)
  (response (string-ascii 20))
)
  (let
    (
      (nudge (unwrap! (get-nudge nudge-id) err-not-found))
      (caller tx-sender)
    )
    (asserts! (is-eq caller (get user nudge)) err-unauthorized)
    (asserts! (is-eq (get status nudge) "pending") err-already-triggered)
    
    (map-set nudges
      { nudge-id: nudge-id }
      (merge nudge {
        status: "responded",
        response: response
      })
    )
    
    (ok true)
  )
)

(define-public (close-window (window-id uint))
  (let
    (
      (window (unwrap! (get-window window-id) err-not-found))
      (caller tx-sender)
    )
    (asserts! (is-eq caller (get user window)) err-unauthorized)
    (asserts! (is-eq (get status window) "active") err-invalid-input)
    
    (map-set opportunity-windows
      { window-id: window-id }
      (merge window { status: "closed" })
    )
    
    (ok true)
  )
)

(define-public (update-pattern-success
  (pattern-id uint)
  (new-success-rate uint)
  (new-confidence uint)
)
  (let
    (
      (pattern (unwrap! (get-pattern pattern-id) err-not-found))
      (caller tx-sender)
    )
    (asserts! (is-eq caller (get user pattern)) err-unauthorized)
    (asserts! (<= new-success-rate u100) err-invalid-input)
    (asserts! (<= new-confidence u100) err-invalid-input)
    
    (map-set temporal-patterns
      { pattern-id: pattern-id }
      (merge pattern {
        success-rate: new-success-rate,
        confidence: new-confidence
      })
    )
    
    (ok true)
  )
)

(define-public (toggle-pattern-status (pattern-id uint))
  (let
    (
      (pattern (unwrap! (get-pattern pattern-id) err-not-found))
      (caller tx-sender)
    )
    (asserts! (is-eq caller (get user pattern)) err-unauthorized)
    
    (map-set temporal-patterns
      { pattern-id: pattern-id }
      (merge pattern { active: (not (get active pattern)) })
    )
    
    (ok (not (get active pattern)))
  )
)

(define-public (update-min-friction-score (new-score uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-score u100) err-invalid-input)
    (var-set min-friction-score new-score)
    (ok true)
  )
)

(define-public (toggle-detection)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set detection-enabled (not (var-get detection-enabled)))
    (ok (var-get detection-enabled))
  )
)

