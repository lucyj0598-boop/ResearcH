;; Research Registry Contract
;; Health Research NFTs - Manages research study registration and NFT minting

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-PRINCIPAL (err u103))
(define-constant ERR-INVALID-AMOUNT (err u104))
(define-constant ERR-STUDY-NOT-ACTIVE (err u105))
(define-constant ERR-INSUFFICIENT-FUNDS (err u106))
(define-constant ERR-MILESTONE-NOT-READY (err u107))
(define-constant ERR-INVALID-STATUS (err u108))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-FUNDING-GOAL u1000000) ;; 1 STX minimum
(define-constant MAX-FUNDING-GOAL u100000000000) ;; 100,000 STX maximum
(define-constant PLATFORM-FEE-BASIS-POINTS u250) ;; 2.5% platform fee

;; Data variables
(define-data-var next-study-id uint u1)
(define-data-var total-studies-created uint u0)
(define-data-var total-funding-raised uint u0)
(define-data-var platform-treasury uint u0)

;; Study status enumeration
(define-constant STATUS-DRAFT u0)
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-FUNDED u2)
(define-constant STATUS-COMPLETED u3)
(define-constant STATUS-CANCELLED u4)

;; Research study data structure
(define-map research-studies
  uint
  {
    researcher: principal,
    title: (string-ascii 256),
    description: (string-utf8 1024),
    funding-goal: uint,
    current-funding: uint,
    status: uint,
    created-at: uint,
    funded-at: (optional uint),
    completion-deadline: uint,
    milestone-count: uint,
    completed-milestones: uint,
    nft-token-id: (optional uint),
    category: (string-ascii 64),
    institution: (string-ascii 128)
  }
)

;; Study milestones
(define-map study-milestones
  { study-id: uint, milestone-id: uint }
  {
    description: (string-utf8 512),
    funding-release: uint,
    target-date: uint,
    completed: bool,
    verified-at: (optional uint),
    verifier: (optional principal)
  }
)

;; NFT ownership tracking
(define-map study-nft-owners
  uint ;; study-id
  principal
)

;; NFT token metadata
(define-map nft-metadata
  uint ;; token-id
  {
    study-id: uint,
    minted-at: uint,
    owner: principal
  }
)

;; Researcher profiles
(define-map researcher-profiles
  principal
  {
    name: (string-ascii 128),
    institution: (string-ascii 128),
    verified: bool,
    studies-created: uint,
    total-funding-raised: uint,
    reputation-score: uint
  }
)

;; Funding contributions
(define-map study-contributors
  { study-id: uint, contributor: principal }
  {
    amount-contributed: uint,
    contribution-date: uint,
    nft-share: uint
  }
)

;; Study categories for organization
(define-map valid-categories
  (string-ascii 64)
  bool
)

;; Initialize valid research categories
(map-set valid-categories "clinical-trial" true)
(map-set valid-categories "basic-research" true)
(map-set valid-categories "public-health" true)
(map-set valid-categories "pharmaceutical" true)
(map-set valid-categories "medical-device" true)
(map-set valid-categories "epidemiology" true)
(map-set valid-categories "genetics" true)
(map-set valid-categories "oncology" true)

;; Public functions

;; Register a new research study
(define-public (register-study 
    (title (string-ascii 256))
    (description (string-utf8 1024))
    (funding-goal uint)
    (completion-deadline uint)
    (category (string-ascii 64))
    (institution (string-ascii 128))
  )
  (let
    (
      (study-id (var-get next-study-id))
      (current-block-height burn-block-height)
    )
    (asserts! (>= funding-goal MIN-FUNDING-GOAL) ERR-INVALID-AMOUNT)
    (asserts! (<= funding-goal MAX-FUNDING-GOAL) ERR-INVALID-AMOUNT)
    (asserts! (> completion-deadline current-block-height) ERR-INVALID-AMOUNT)
    (asserts! (is-some (map-get? valid-categories category)) ERR-INVALID-STATUS)
    
    ;; Create the study record
    (map-set research-studies study-id {
      researcher: tx-sender,
      title: title,
      description: description,
      funding-goal: funding-goal,
      current-funding: u0,
      status: STATUS-DRAFT,
      created-at: current-block-height,
      funded-at: none,
      completion-deadline: completion-deadline,
      milestone-count: u0,
      completed-milestones: u0,
      nft-token-id: none,
      category: category,
      institution: institution
    })
    
    ;; Update researcher profile
    (update-researcher-profile tx-sender institution)
    
    ;; Update counters
    (var-set next-study-id (+ study-id u1))
    (var-set total-studies-created (+ (var-get total-studies-created) u1))
    
    (ok study-id)
  )
)

;; Add milestone to a study
(define-public (add-milestone
    (study-id uint)
    (description (string-utf8 512))
    (funding-release uint)
    (target-date uint)
  )
  (let
    (
      (study (unwrap! (map-get? research-studies study-id) ERR-NOT-FOUND))
      (milestone-id (get milestone-count study))
    )
    (asserts! (is-eq (get researcher study) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (<= (get status study) STATUS-ACTIVE) ERR-INVALID-STATUS)
    (asserts! (> target-date burn-block-height) ERR-INVALID-AMOUNT)
    (asserts! (> funding-release u0) ERR-INVALID-AMOUNT)
    
    ;; Add milestone
    (map-set study-milestones 
      { study-id: study-id, milestone-id: milestone-id }
      {
        description: description,
        funding-release: funding-release,
        target-date: target-date,
        completed: false,
        verified-at: none,
        verifier: none
      }
    )
    
    ;; Update study milestone count
    (map-set research-studies study-id
      (merge study { milestone-count: (+ milestone-id u1) })
    )
    
    (ok milestone-id)
  )
)

;; Activate study for funding
(define-public (activate-study (study-id uint))
  (let
    (
      (study (unwrap! (map-get? research-studies study-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get researcher study) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status study) STATUS-DRAFT) ERR-INVALID-STATUS)
    (asserts! (> (get milestone-count study) u0) ERR-INVALID-STATUS)
    
    ;; Update study status
    (map-set research-studies study-id
      (merge study { status: STATUS-ACTIVE })
    )
    
    (ok true)
  )
)

;; Complete milestone (only researcher can mark as completed)
(define-public (complete-milestone (study-id uint) (milestone-id uint))
  (let
    (
      (study (unwrap! (map-get? research-studies study-id) ERR-NOT-FOUND))
      (milestone (unwrap! (map-get? study-milestones { study-id: study-id, milestone-id: milestone-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get researcher study) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status study) STATUS-FUNDED) ERR-STUDY-NOT-ACTIVE)
    (asserts! (is-eq (get completed milestone) false) ERR-INVALID-STATUS)
    
    ;; Mark milestone as completed
    (map-set study-milestones 
      { study-id: study-id, milestone-id: milestone-id }
      (merge milestone { 
        completed: true, 
        verified-at: (some burn-block-height),
        verifier: (some tx-sender)
      })
    )
    
    ;; Update study completed milestones
    (let
      (
        (new-completed-count (+ (get completed-milestones study) u1))
      )
      (map-set research-studies study-id
        (merge study { completed-milestones: new-completed-count })
      )
      
      ;; Check if all milestones completed
      (if (is-eq new-completed-count (get milestone-count study))
        (map-set research-studies study-id
          (merge study { 
            completed-milestones: new-completed-count,
            status: STATUS-COMPLETED 
          })
        )
        true
      )
    )
    
    (ok true)
  )
)

;; Read-only functions

;; Get study details
(define-read-only (get-study (study-id uint))
  (map-get? research-studies study-id)
)

;; Get milestone details
(define-read-only (get-milestone (study-id uint) (milestone-id uint))
  (map-get? study-milestones { study-id: study-id, milestone-id: milestone-id })
)

;; Get researcher profile
(define-read-only (get-researcher-profile (researcher principal))
  (map-get? researcher-profiles researcher)
)

;; Get study NFT owner
(define-read-only (get-study-nft-owner (study-id uint))
  (map-get? study-nft-owners study-id)
)

;; Get platform stats
(define-read-only (get-platform-stats)
  {
    total-studies: (var-get total-studies-created),
    total-funding: (var-get total-funding-raised),
    platform-treasury: (var-get platform-treasury),
    next-study-id: (var-get next-study-id)
  }
)

;; Check if category is valid
(define-read-only (is-valid-category (category (string-ascii 64)))
  (default-to false (map-get? valid-categories category))
)

;; Get study contributor details
(define-read-only (get-contributor-details (study-id uint) (contributor principal))
  (map-get? study-contributors { study-id: study-id, contributor: contributor })
)

;; Private functions

;; Update researcher profile
(define-private (update-researcher-profile (researcher principal) (institution (string-ascii 128)))
  (let
    (
      (current-profile (default-to 
        {
          name: "",
          institution: institution,
          verified: false,
          studies-created: u0,
          total-funding-raised: u0,
          reputation-score: u100
        }
        (map-get? researcher-profiles researcher)
      ))
    )
    (map-set researcher-profiles researcher
      (merge current-profile { 
        studies-created: (+ (get studies-created current-profile) u1),
        institution: institution
      })
    )
  )
)

