;; title: census-registry
;; version: 1.0.0
;; summary: Census Registry for PopDAO - Manages demographic data collection and verification
;; description: This contract handles the collection, verification, and statistical aggregation
;;              of anonymized demographic data for the PopDAO census system.

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_INVALID_DATA (err u101))
(define-constant ERR_ALREADY_REGISTERED (err u102))
(define-constant ERR_NOT_FOUND (err u103))
(define-constant ERR_INVALID_CATEGORY (err u104))
(define-constant ERR_VERIFICATION_FAILED (err u105))
(define-constant ERR_INSUFFICIENT_STAKE (err u106))
(define-constant ERR_CENSUS_CLOSED (err u107))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_VERIFICATION_STAKE u1000)
(define-constant CENSUS_REWARD_AMOUNT u100)
(define-constant VERIFICATION_REWARD u50)

;; Data Variables
(define-data-var census-active bool true)
(define-data-var total-participants uint u0)
(define-data-var total-verified-participants uint u0)
(define-data-var census-id uint u1)
(define-data-var verification-threshold uint u3)
(define-data-var contract-owner principal CONTRACT_OWNER)

;; Define demographic categories
(define-constant VALID_AGE_GROUPS 
  (list "18-24" "25-34" "35-44" "45-54" "55-64" "65-plus"))

(define-constant VALID_REGIONS 
  (list "n-america" "s-america" "europe" "asia" "africa" "oceania"))

(define-constant VALID_EDUCATION_LEVELS 
  (list "none" "primary" "secondary" "bachelors" "masters" "doctorate"))

;; Data Maps
(define-map participant-registry 
  { participant: principal } 
  {
    participant-id: (buff 32),
    age-group: (string-ascii 20),
    region: (string-ascii 20),
    education: (string-ascii 20),
    verification-count: uint,
    verified: bool,
    registration-block: uint,
    last-update-block: uint
  }
)

(define-map verifier-registry 
  { verifier: principal }
  {
    total-verifications: uint,
    successful-verifications: uint,
    stake-amount: uint,
    reputation-score: uint,
    active: bool
  }
)

(define-map verification-requests 
  { request-id: uint }
  {
    participant: principal,
    verifier: principal,
    verification-hash: (buff 32),
    status: (string-ascii 20),
    timestamp: uint,
    reward-claimed: bool
  }
)

(define-map demographic-statistics 
  { category: (string-ascii 50) }
  {
    count: uint,
    verified-count: uint,
    last-updated: uint
  }
)

(define-map census-snapshots 
  { census-id: uint }
  {
    total-participants: uint,
    verified-participants: uint,
    start-block: uint,
    end-block: uint,
    active: bool
  }
)

;; Private Variables for ID generation
(define-data-var next-request-id uint u1)

;; Public Functions

;; Submit census data for a participant
(define-public (submit-census-data (age-group (string-ascii 20)) 
                                   (region (string-ascii 20)) 
                                   (education (string-ascii 20)))
  (let (
    (participant tx-sender)
    (participant-id (hash160 (concat (concat (unwrap-panic (to-consensus-buff? participant)) 
                                             (unwrap-panic (to-consensus-buff? stacks-block-height)))
                                     (unwrap-panic (to-consensus-buff? (var-get census-id))))))
  )
    ;; Check if census is active
    (asserts! (var-get census-active) ERR_CENSUS_CLOSED)
    
    ;; Check if participant is already registered
    (asserts! (is-none (map-get? participant-registry { participant: participant })) ERR_ALREADY_REGISTERED)
    
    ;; Validate demographic categories
    (asserts! (is-valid-age-group age-group) ERR_INVALID_CATEGORY)
    (asserts! (is-valid-region region) ERR_INVALID_CATEGORY)
    (asserts! (is-valid-education education) ERR_INVALID_CATEGORY)
    
    ;; Register participant
    (map-set participant-registry
      { participant: participant }
      {
        participant-id: participant-id,
        age-group: age-group,
        region: region,
        education: education,
        verification-count: u0,
        verified: false,
        registration-block: stacks-block-height,
        last-update-block: stacks-block-height
      }
    )
    
    ;; Update statistics
    (update-demographic-stat age-group false)
    (update-demographic-stat region false)
    (update-demographic-stat education false)
    
    ;; Update total participants
    (var-set total-participants (+ (var-get total-participants) u1))
    
    (ok participant-id)
  )
)

;; Register as a verifier (requires stake)
(define-public (register-verifier (stake-amount uint))
  (let (
    (verifier tx-sender)
  )
    ;; Check minimum stake requirement
    (asserts! (>= stake-amount MIN_VERIFICATION_STAKE) ERR_INSUFFICIENT_STAKE)
    
    ;; Register verifier
    (map-set verifier-registry
      { verifier: verifier }
      {
        total-verifications: u0,
        successful-verifications: u0,
        stake-amount: stake-amount,
        reputation-score: u100, ;; Starting reputation
        active: true
      }
    )
    
    (ok true)
  )
)

;; Submit verification for a participant
(define-public (verify-participant (participant principal) (verification-hash (buff 32)))
  (let (
    (verifier tx-sender)
    (request-id (var-get next-request-id))
    (verifier-data (unwrap! (map-get? verifier-registry { verifier: verifier }) ERR_NOT_AUTHORIZED))
    (participant-data (unwrap! (map-get? participant-registry { participant: participant }) ERR_NOT_FOUND))
  )
    ;; Check if verifier is active
    (asserts! (get active verifier-data) ERR_NOT_AUTHORIZED)
    
    ;; Create verification request
    (map-set verification-requests
      { request-id: request-id }
      {
        participant: participant,
        verifier: verifier,
        verification-hash: verification-hash,
        status: "pending",
        timestamp: stacks-block-height,
        reward-claimed: false
      }
    )
    
    ;; Update verifier stats
    (map-set verifier-registry
      { verifier: verifier }
      (merge verifier-data { total-verifications: (+ (get total-verifications verifier-data) u1) })
    )
    
    ;; Increment request ID
    (var-set next-request-id (+ request-id u1))
    
    (ok request-id)
  )
)

;; Confirm verification and update participant status
(define-public (confirm-verification (request-id uint))
  (let (
    (request-data (unwrap! (map-get? verification-requests { request-id: request-id }) ERR_NOT_FOUND))
    (participant (get participant request-data))
    (verifier (get verifier request-data))
    (participant-data (unwrap! (map-get? participant-registry { participant: participant }) ERR_NOT_FOUND))
    (verifier-data (unwrap! (map-get? verifier-registry { verifier: verifier }) ERR_NOT_FOUND))
    (current-verifications (get verification-count participant-data))
  )
    ;; Only contract owner can confirm verifications (in practice, this could be automated)
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    ;; Update verification request status
    (map-set verification-requests
      { request-id: request-id }
      (merge request-data { status: "confirmed" })
    )
    
    ;; Update participant verification count
    (let (
      (new-verification-count (+ current-verifications u1))
      (is-now-verified (>= new-verification-count (var-get verification-threshold)))
    )
      (map-set participant-registry
        { participant: participant }
        (merge participant-data 
               {
                 verification-count: new-verification-count,
                 verified: is-now-verified,
                 last-update-block: stacks-block-height
               })
      )
      
      ;; If participant is newly verified, update statistics
      (if is-now-verified
        (begin
          (update-demographic-stat (get age-group participant-data) true)
          (update-demographic-stat (get region participant-data) true)
          (update-demographic-stat (get education participant-data) true)
          (var-set total-verified-participants (+ (var-get total-verified-participants) u1))
        )
        true
      )
    )
    
    ;; Update verifier stats
    (map-set verifier-registry
      { verifier: verifier }
      (merge verifier-data 
             {
               successful-verifications: (+ (get successful-verifications verifier-data) u1),
               reputation-score: (+ (get reputation-score verifier-data) u10)
             })
    )
    
    (ok true)
  )
)

;; Administrative function to close current census
(define-public (close-census)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    ;; Save current census snapshot
    (map-set census-snapshots
      { census-id: (var-get census-id) }
      {
        total-participants: (var-get total-participants),
        verified-participants: (var-get total-verified-participants),
        start-block: u0, ;; Would be set when census starts
        end-block: stacks-block-height,
        active: false
      }
    )
    
    ;; Mark census as inactive
    (var-set census-active false)
    
    (ok true)
  )
)

;; Read-only Functions

;; Get participant information
(define-read-only (get-participant-info (participant principal))
  (map-get? participant-registry { participant: participant })
)

;; Get verifier information
(define-read-only (get-verifier-info (verifier principal))
  (map-get? verifier-registry { verifier: verifier })
)

;; Get verification request details
(define-read-only (get-verification-request (request-id uint))
  (map-get? verification-requests { request-id: request-id })
)

;; Get demographic statistics for a category
(define-read-only (get-demographic-stats (category (string-ascii 50)))
  (map-get? demographic-statistics { category: category })
)

;; Get total census statistics
(define-read-only (get-census-summary)
  {
    total-participants: (var-get total-participants),
    verified-participants: (var-get total-verified-participants),
    census-active: (var-get census-active),
    current-census-id: (var-get census-id),
    verification-threshold: (var-get verification-threshold)
  }
)

;; Get census snapshot by ID
(define-read-only (get-census-snapshot (snapshot-id uint))
  (map-get? census-snapshots { census-id: snapshot-id })
)

;; Check if participant is verified
(define-read-only (is-participant-verified (participant principal))
  (match (map-get? participant-registry { participant: participant })
    participant-data (get verified participant-data)
    false
  )
)

;; Get all valid categories for reference
(define-read-only (get-valid-categories)
  {
    age-groups: VALID_AGE_GROUPS,
    regions: VALID_REGIONS,
    education-levels: VALID_EDUCATION_LEVELS
  }
)

;; Private Functions

;; Update demographic statistics
(define-private (update-demographic-stat (category (string-ascii 50)) (verified bool))
  (let (
    (current-stats (default-to 
      { count: u0, verified-count: u0, last-updated: u0 }
      (map-get? demographic-statistics { category: category })
    ))
  )
    (map-set demographic-statistics
      { category: category }
      {
        count: (+ (get count current-stats) u1),
        verified-count: (if verified 
                         (+ (get verified-count current-stats) u1)
                         (get verified-count current-stats)),
        last-updated: stacks-block-height
      }
    )
  )
)

;; Validate demographic categories by string comparison
(define-private (is-valid-age-group (age-group (string-ascii 20)))
  (or (is-eq age-group "18-24")
      (is-eq age-group "25-34")
      (is-eq age-group "35-44")
      (is-eq age-group "45-54")
      (is-eq age-group "55-64")
      (is-eq age-group "65-plus"))
)

(define-private (is-valid-region (region (string-ascii 20)))
  (or (is-eq region "n-america")
      (is-eq region "s-america")
      (is-eq region "europe")
      (is-eq region "asia")
      (is-eq region "africa")
      (is-eq region "oceania"))
)

(define-private (is-valid-education (education (string-ascii 20)))
  (or (is-eq education "none")
      (is-eq education "primary")
      (is-eq education "secondary")
      (is-eq education "bachelors")
      (is-eq education "masters")
      (is-eq education "doctorate"))
)
