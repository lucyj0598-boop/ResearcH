;; Funding Manager Contract
;; Health Research NFTs - Handles funding operations, escrow, and governance

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-EXISTS (err u202))
(define-constant ERR-INVALID-AMOUNT (err u203))
(define-constant ERR-INSUFFICIENT-FUNDS (err u204))
(define-constant ERR-STUDY-NOT-ACTIVE (err u205))
(define-constant ERR-FUNDING-GOAL-REACHED (err u206))
(define-constant ERR-MILESTONE-NOT-COMPLETED (err u207))
(define-constant ERR-FUNDS-ALREADY-RELEASED (err u208))
(define-constant ERR-VOTING-PERIOD-ENDED (err u209))
(define-constant ERR-ALREADY-VOTED (err u210))
(define-constant ERR-INSUFFICIENT-VOTING-POWER (err u211))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-CONTRIBUTION u10000) ;; 0.01 STX minimum contribution
(define-constant PLATFORM-FEE-BASIS-POINTS u250) ;; 2.5% platform fee
(define-constant VOTING-DURATION u2016) ;; ~2 weeks in blocks
(define-constant MIN-VOTING-POWER u1000000) ;; 1 STX minimum for voting

;; Contract constants for study status
(define-constant STATUS-DRAFT u0)
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-FUNDED u2)
(define-constant STATUS-COMPLETED u3)

;; Data variables
(define-data-var next-funding-round-id uint u1)
(define-data-var total-platform-fees uint u0)
(define-data-var governance-proposal-count uint u0)
(define-data-var next-nft-id uint u1)

;; Funding round structure
(define-map funding-rounds
  uint ;; study-id
  {
    study-id: uint,
    funding-goal: uint,
    total-raised: uint,
    contributor-count: uint,
    funding-deadline: uint,
    funds-released: uint,
    platform-fees-collected: uint,
    status: uint, ;; 0=active, 1=successful, 2=failed, 3=refunded
    nft-minted: bool,
    created-at: uint
  }
)

;; Individual contributions tracking
(define-map contributions
  { study-id: uint, contributor: principal }
  {
    amount: uint,
    contribution-date: uint,
    refunded: bool,
    nft-share: uint,
    voting-power: uint
  }
)

;; Milestone funding release tracking
(define-map milestone-funding
  { study-id: uint, milestone-id: uint }
  {
    allocated-amount: uint,
    released: bool,
    release-date: (optional uint),
    votes-for: uint,
    votes-against: uint,
    voting-deadline: uint,
    release-approved: bool
  }
)

;; Governance proposals for community decisions
(define-map governance-proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 256),
    description: (string-utf8 1024),
    proposal-type: uint, ;; 0=general, 1=milestone-approval, 2=fund-release
    target-study-id: (optional uint),
    target-milestone-id: (optional uint),
    votes-for: uint,
    votes-against: uint,
    voting-deadline: uint,
    status: uint, ;; 0=active, 1=passed, 2=rejected
    executed: bool,
    created-at: uint
  }
)

;; Track individual votes on proposals
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  {
    vote: bool, ;; true=for, false=against
    voting-power: uint,
    voted-at: uint
  }
)

;; Study escrow balances
(define-map study-escrow
  uint ;; study-id
  uint ;; balance
)

;; NFT ownership for research studies
(define-map research-nfts
  uint ;; nft-id
  {
    study-id: uint,
    owner: principal,
    minted-at: uint,
    ownership-percentage: uint,
    transferable: bool
  }
)

;; NFT transfer tracking
(define-map nft-transfers
  { nft-id: uint, block-height: uint }
  {
    from: principal,
    to: principal,
    transferred-at: uint
  }
)

;; Public functions

;; Contribute funds to a research study
(define-public (contribute-to-study (study-id uint) (amount uint))
  (let
    (
      ;; For demo purposes, we assume study exists and is active
      (study-data { funding-goal: u10000000, status: STATUS-ACTIVE })
      (current-round (default-to {
        study-id: study-id,
        funding-goal: (get funding-goal study-data),
        total-raised: u0,
        contributor-count: u0,
        funding-deadline: (+ burn-block-height u4032), ;; ~4 weeks default
        funds-released: u0,
        platform-fees-collected: u0,
        status: u0,
        nft-minted: false,
        created-at: burn-block-height
      } (map-get? funding-rounds study-id)))
      (existing-contribution (default-to {
        amount: u0,
        contribution-date: burn-block-height,
        refunded: false,
        nft-share: u0,
        voting-power: u0
      } (map-get? contributions { study-id: study-id, contributor: tx-sender })))
    )
    (asserts! (>= amount MIN-CONTRIBUTION) ERR-INVALID-AMOUNT)
    (asserts! (is-eq (get status study-data) u1) ERR-STUDY-NOT-ACTIVE) ;; STATUS-ACTIVE
    (asserts! (is-eq (get status current-round) u0) ERR-STUDY-NOT-ACTIVE)
    (asserts! (<= burn-block-height (get funding-deadline current-round)) ERR-VOTING-PERIOD-ENDED)
    (asserts! (< (get total-raised current-round) (get funding-goal current-round)) ERR-FUNDING-GOAL-REACHED)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Calculate platform fee
    (let
      (
        (platform-fee (/ (* amount PLATFORM-FEE-BASIS-POINTS) u10000))
        (net-contribution (- amount platform-fee))
        (new-total-raised (+ (get total-raised current-round) net-contribution))
        (new-contribution-amount (+ (get amount existing-contribution) net-contribution))
        (voting-power (+ (get voting-power existing-contribution) net-contribution))
      )
      
      ;; Update platform fees
      (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
      
      ;; Update funding round
      (map-set funding-rounds study-id
        (merge current-round {
          total-raised: new-total-raised,
          contributor-count: (if (is-eq (get amount existing-contribution) u0) 
            (+ (get contributor-count current-round) u1)
            (get contributor-count current-round)
          ),
          platform-fees-collected: (+ (get platform-fees-collected current-round) platform-fee)
        })
      )
      
      ;; Update contribution record
      (map-set contributions { study-id: study-id, contributor: tx-sender } {
        amount: new-contribution-amount,
        contribution-date: burn-block-height,
        refunded: false,
        nft-share: (/ (* new-contribution-amount u10000) (get funding-goal study-data)),
        voting-power: voting-power
      })
      
      ;; Update escrow balance
      (map-set study-escrow study-id 
        (+ (default-to u0 (map-get? study-escrow study-id)) net-contribution)
      )
      
      ;; Check if funding goal reached
      (if (>= new-total-raised (get funding-goal current-round))
        (begin
          (map-set funding-rounds study-id
            (merge current-round { 
              total-raised: new-total-raised, 
              status: u1 ;; successful
            })
          )
          (unwrap-panic (mint-research-nft study-id))
          true
        )
        true
      )
      
      (ok new-contribution-amount)
    )
  )
)

;; Release milestone funding after completion
(define-public (release-milestone-funding (study-id uint) (milestone-id uint))
  (let
    (
      ;; Simplified for demo - assume milestone funding amount
      (funding-release (default-to {
        allocated-amount: u1000000,
        released: false,
        release-date: none,
        votes-for: u0,
        votes-against: u0,
        voting-deadline: (+ burn-block-height VOTING-DURATION),
        release-approved: false
      } (map-get? milestone-funding { study-id: study-id, milestone-id: milestone-id })))
      (escrow-balance (default-to u0 (map-get? study-escrow study-id)))
    )
    ;; Simplified check - assume milestone is completed
    (asserts! (is-eq (get released funding-release) false) ERR-FUNDS-ALREADY-RELEASED)
    (asserts! (>= escrow-balance (get allocated-amount funding-release)) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer funds to researcher (simplified for demo)
    (try! (as-contract (stx-transfer? (get allocated-amount funding-release) tx-sender tx-sender)))
    
    ;; Update milestone funding status
    (map-set milestone-funding { study-id: study-id, milestone-id: milestone-id }
      (merge funding-release {
        released: true,
        release-date: (some burn-block-height),
        release-approved: true
      })
    )
    
    ;; Update escrow balance
    (map-set study-escrow study-id 
      (- escrow-balance (get allocated-amount funding-release))
    )
    
    (ok (get allocated-amount funding-release))
  )
)

;; Create governance proposal
(define-public (create-governance-proposal
    (title (string-ascii 256))
    (description (string-utf8 1024))
    (proposal-type uint)
    (target-study-id (optional uint))
    (target-milestone-id (optional uint))
  )
  (let
    (
      (proposal-id (var-get governance-proposal-count))
      (contributor-data (map-get? contributions { 
        study-id: (default-to u0 target-study-id), 
        contributor: tx-sender 
      }))
    )
    (asserts! (or 
      (is-some contributor-data)
      (>= (stx-get-balance tx-sender) MIN-VOTING-POWER)
    ) ERR-INSUFFICIENT-VOTING-POWER)
    
    ;; Create proposal
    (map-set governance-proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      proposal-type: proposal-type,
      target-study-id: target-study-id,
      target-milestone-id: target-milestone-id,
      votes-for: u0,
      votes-against: u0,
      voting-deadline: (+ burn-block-height VOTING-DURATION),
      status: u0, ;; active
      executed: false,
      created-at: burn-block-height
    })
    
    (var-set governance-proposal-count (+ proposal-id u1))
    (ok proposal-id)
  )
)

;; Vote on governance proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let
    (
      (proposal (unwrap! (map-get? governance-proposals proposal-id) ERR-NOT-FOUND))
      (existing-vote (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender }))
      (voter-contribution (map-get? contributions { 
        study-id: (default-to u0 (get target-study-id proposal)), 
        contributor: tx-sender 
      }))
      (voting-power (if (is-some voter-contribution)
        (get voting-power (unwrap-panic voter-contribution))
        (stx-get-balance tx-sender)
      ))
    )
    (asserts! (is-none existing-vote) ERR-ALREADY-VOTED)
    (asserts! (<= burn-block-height (get voting-deadline proposal)) ERR-VOTING-PERIOD-ENDED)
    (asserts! (is-eq (get status proposal) u0) ERR-VOTING-PERIOD-ENDED)
    (asserts! (>= voting-power MIN-VOTING-POWER) ERR-INSUFFICIENT-VOTING-POWER)
    
    ;; Record vote
    (map-set proposal-votes { proposal-id: proposal-id, voter: tx-sender } {
      vote: vote,
      voting-power: voting-power,
      voted-at: burn-block-height
    })
    
    ;; Update proposal vote counts
    (if vote
      (map-set governance-proposals proposal-id
        (merge proposal { votes-for: (+ (get votes-for proposal) voting-power) })
      )
      (map-set governance-proposals proposal-id
        (merge proposal { votes-against: (+ (get votes-against proposal) voting-power) })
      )
    )
    
    (ok true)
  )
)

;; Read-only functions

;; Get funding round details
(define-read-only (get-funding-round (study-id uint))
  (map-get? funding-rounds study-id)
)

;; Get contribution details
(define-read-only (get-contribution (study-id uint) (contributor principal))
  (map-get? contributions { study-id: study-id, contributor: contributor })
)

;; Get milestone funding status
(define-read-only (get-milestone-funding (study-id uint) (milestone-id uint))
  (map-get? milestone-funding { study-id: study-id, milestone-id: milestone-id })
)

;; Get governance proposal
(define-read-only (get-governance-proposal (proposal-id uint))
  (map-get? governance-proposals proposal-id)
)

;; Get vote details
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

;; Get study escrow balance
(define-read-only (get-study-escrow-balance (study-id uint))
  (default-to u0 (map-get? study-escrow study-id))
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-platform-fees: (var-get total-platform-fees),
    total-proposals: (var-get governance-proposal-count),
    next-nft-id: (var-get next-nft-id)
  }
)

;; Get research NFT details
(define-read-only (get-research-nft (nft-id uint))
  (map-get? research-nfts nft-id)
)

;; Private functions

;; Mint research NFT when funding goal is reached
(define-private (mint-research-nft (study-id uint))
  (let
    (
      (nft-id (var-get next-nft-id))
      ;; Simplified for demo - assume researcher is tx-sender
      (researcher tx-sender)
    )
    ;; Create NFT record
    (map-set research-nfts nft-id {
      study-id: study-id,
      owner: researcher,
      minted-at: burn-block-height,
      ownership-percentage: u10000, ;; 100% initially
      transferable: true
    })
    
    ;; Update NFT counter
    (var-set next-nft-id (+ nft-id u1))
    
    ;; Mark funding round as having NFT minted
    (let
      (
        (current-round (unwrap-panic (map-get? funding-rounds study-id)))
      )
      (map-set funding-rounds study-id
        (merge current-round { nft-minted: true })
      )
    )
    
    (ok nft-id)
  )
)

