;; title: dao-governance
;; version: 1.0.0
;; summary: DAO Governance for PopDAO - Manages proposals, voting, and treasury
;; description: This contract handles the governance mechanisms for PopDAO including
;;              proposal creation, voting, delegation, and treasury management.

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u201))
(define-constant ERR_INVALID_VOTING_PERIOD (err u202))
(define-constant ERR_VOTING_ENDED (err u203))
(define-constant ERR_VOTING_NOT_ENDED (err u204))
(define-constant ERR_ALREADY_VOTED (err u205))
(define-constant ERR_INSUFFICIENT_TOKENS (err u206))
(define-constant ERR_PROPOSAL_ALREADY_EXECUTED (err u207))
(define-constant ERR_QUORUM_NOT_MET (err u208))
(define-constant ERR_PROPOSAL_REJECTED (err u209))
(define-constant ERR_INVALID_DELEGATION (err u210))
(define-constant ERR_TREASURY_INSUFFICIENT (err u211))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_PROPOSAL_THRESHOLD u1000) ;; Minimum tokens to create proposal
(define-constant DEFAULT_VOTING_PERIOD u144) ;; Default voting period in blocks (~24 hours)
(define-constant QUORUM_THRESHOLD u1000) ;; Minimum votes for valid proposal
(define-constant EXECUTION_DELAY u144) ;; Delay before execution in blocks
(define-constant MAX_PROPOSAL_DESCRIPTION_LENGTH u500)

;; Proposal Types
(define-constant PROPOSAL_TYPE_PARAMETER "parameter")
(define-constant PROPOSAL_TYPE_TREASURY "treasury")
(define-constant PROPOSAL_TYPE_GOVERNANCE "governance")
(define-constant PROPOSAL_TYPE_CENSUS "census")

;; Data Variables
(define-data-var contract-owner principal CONTRACT_OWNER)
(define-data-var next-proposal-id uint u1)
(define-data-var total-governance-tokens uint u0)
(define-data-var treasury-balance uint u0)
(define-data-var governance-active bool true)
(define-data-var proposal-threshold uint MIN_PROPOSAL_THRESHOLD)
(define-data-var voting-period uint DEFAULT_VOTING_PERIOD)
(define-data-var quorum-requirement uint QUORUM_THRESHOLD)

;; Data Maps

;; Member registry with governance tokens and delegation
(define-map member-registry 
  { member: principal }
  {
    governance-tokens: uint,
    delegated-tokens: uint,
    delegate: (optional principal),
    joined-block: uint,
    last-activity: uint,
    reputation: uint
  }
)

;; Proposals registry
(define-map proposals 
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: (string-ascii 20),
    target-contract: (optional principal),
    target-function: (optional (string-ascii 50)),
    parameters: (optional (string-ascii 200)),
    amount: uint, ;; For treasury proposals
    recipient: (optional principal), ;; For treasury proposals
    votes-for: uint,
    votes-against: uint,
    total-votes: uint,
    start-block: uint,
    end-block: uint,
    executed: bool,
    execution-block: (optional uint),
    status: (string-ascii 20) ;; pending, active, passed, rejected, executed
  }
)

;; Individual votes on proposals
(define-map votes 
  { proposal-id: uint, voter: principal }
  {
    vote: bool, ;; true for yes, false for no
    voting-power: uint,
    block-height: uint,
    delegated-from: (optional principal)
  }
)

;; Delegation mappings
(define-map delegations 
  { delegator: principal, delegate: principal }
  {
    tokens-delegated: uint,
    delegation-block: uint,
    active: bool
  }
)

;; Treasury transactions
(define-map treasury-transactions 
  { transaction-id: uint }
  {
    proposal-id: uint,
    recipient: principal,
    amount: uint,
    transaction-type: (string-ascii 20),
    executed-block: uint,
    description: (string-ascii 200)
  }
)

;; Governance parameters history
(define-map parameter-history 
  { parameter-name: (string-ascii 50), block-height: uint }
  {
    old-value: uint,
    new-value: uint,
    proposal-id: uint
  }
)

;; Private variables
(define-data-var next-transaction-id uint u1)

;; Public Functions

;; Join DAO as a member (can earn tokens through census participation)
(define-public (join-dao)
  (let (
    (member tx-sender)
  )
    ;; Check if already a member
    (asserts! (is-none (map-get? member-registry { member: member })) ERR_NOT_AUTHORIZED)
    
    ;; Register new member
    (map-set member-registry
      { member: member }
      {
        governance-tokens: u0,
        delegated-tokens: u0,
        delegate: none,
        joined-block: stacks-block-height,
        last-activity: stacks-block-height,
        reputation: u100 ;; Starting reputation
      }
    )
    
    (ok true)
  )
)

;; Award governance tokens (typically called by census contract)
(define-public (award-governance-tokens (recipient principal) (amount uint))
  (let (
    (member-data (unwrap! (map-get? member-registry { member: recipient }) ERR_NOT_AUTHORIZED))
    (current-tokens (get governance-tokens member-data))
  )
    ;; Only contract owner or authorized contracts can award tokens
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    ;; Update member tokens
    (map-set member-registry
      { member: recipient }
      (merge member-data 
             {
               governance-tokens: (+ current-tokens amount),
               last-activity: stacks-block-height
             })
    )
    
    ;; Update total governance tokens
    (var-set total-governance-tokens (+ (var-get total-governance-tokens) amount))
    
    (ok true)
  )
)

;; Create a new governance proposal
(define-public (create-proposal (title (string-ascii 100))
                                (description (string-ascii 500))
                                (proposal-type (string-ascii 20))
                                (amount uint)
                                (recipient (optional principal))
                                (voting-duration uint))
  (let (
    (proposer tx-sender)
    (proposal-id (var-get next-proposal-id))
    (member-data (unwrap! (map-get? member-registry { member: proposer }) ERR_NOT_AUTHORIZED))
    (voting-power (get-member-voting-power proposer))
  )
    ;; Check governance is active
    (asserts! (var-get governance-active) ERR_NOT_AUTHORIZED)
    
    ;; Check if proposer has enough tokens
    (asserts! (>= voting-power (var-get proposal-threshold)) ERR_INSUFFICIENT_TOKENS)
    
    ;; Validate voting duration
    (asserts! (and (>= voting-duration u72) (<= voting-duration u1008)) ERR_INVALID_VOTING_PERIOD)
    
    ;; Create proposal
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: proposer,
        title: title,
        description: description,
        proposal-type: proposal-type,
        target-contract: none,
        target-function: none,
        parameters: none,
        amount: amount,
        recipient: recipient,
        votes-for: u0,
        votes-against: u0,
        total-votes: u0,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height voting-duration),
        executed: false,
        execution-block: none,
        status: "active"
      }
    )
    
    ;; Update member activity
    (map-set member-registry
      { member: proposer }
      (merge member-data { last-activity: stacks-block-height })
    )
    
    ;; Increment proposal ID
    (var-set next-proposal-id (+ proposal-id u1))
    
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool) (voting-power uint))
  (let (
    (voter tx-sender)
    (proposal-data (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    (member-data (unwrap! (map-get? member-registry { member: voter }) ERR_NOT_AUTHORIZED))
    (max-voting-power (get-member-voting-power voter))
  )
    ;; Check if proposal is active
    (asserts! (is-eq (get status proposal-data) "active") ERR_VOTING_ENDED)
    
    ;; Check if voting period hasn't ended
    (asserts! (< stacks-block-height (get end-block proposal-data)) ERR_VOTING_ENDED)
    
    ;; Check if voter hasn't already voted
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: voter })) ERR_ALREADY_VOTED)
    
    ;; Check voting power doesn't exceed member's available tokens
    (asserts! (<= voting-power max-voting-power) ERR_INSUFFICIENT_TOKENS)
    
    ;; Record vote
    (map-set votes
      { proposal-id: proposal-id, voter: voter }
      {
        vote: vote,
        voting-power: voting-power,
        block-height: stacks-block-height,
        delegated-from: none
      }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal-data
             {
               votes-for: (if vote 
                            (+ (get votes-for proposal-data) voting-power)
                            (get votes-for proposal-data)),
               votes-against: (if vote 
                                (get votes-against proposal-data)
                                (+ (get votes-against proposal-data) voting-power)),
               total-votes: (+ (get total-votes proposal-data) voting-power)
             })
    )
    
    ;; Update member activity
    (map-set member-registry
      { member: voter }
      (merge member-data { last-activity: stacks-block-height })
    )
    
    (ok true)
  )
)

;; Delegate voting power to another member
(define-public (delegate-voting-power (delegate principal) (token-amount uint))
  (let (
    (delegator tx-sender)
    (delegator-data (unwrap! (map-get? member-registry { member: delegator }) ERR_NOT_AUTHORIZED))
    (delegate-data (unwrap! (map-get? member-registry { member: delegate }) ERR_INVALID_DELEGATION))
    (available-tokens (get governance-tokens delegator-data))
  )
    ;; Check if delegator has enough tokens
    (asserts! (<= token-amount available-tokens) ERR_INSUFFICIENT_TOKENS)
    
    ;; Check not delegating to self
    (asserts! (not (is-eq delegator delegate)) ERR_INVALID_DELEGATION)
    
    ;; Create delegation record
    (map-set delegations
      { delegator: delegator, delegate: delegate }
      {
        tokens-delegated: token-amount,
        delegation-block: stacks-block-height,
        active: true
      }
    )
    
    ;; Update delegator's delegated tokens
    (map-set member-registry
      { member: delegator }
      (merge delegator-data
             {
               delegated-tokens: (+ (get delegated-tokens delegator-data) token-amount),
               delegate: (some delegate)
             })
    )
    
    (ok true)
  )
)

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal-data (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR_PROPOSAL_NOT_FOUND))
    (votes-for (get votes-for proposal-data))
    (votes-against (get votes-against proposal-data))
    (total-votes (get total-votes proposal-data))
  )
    ;; Check proposal hasn't been executed
    (asserts! (not (get executed proposal-data)) ERR_PROPOSAL_ALREADY_EXECUTED)
    
    ;; Check voting period has ended
    (asserts! (>= stacks-block-height (get end-block proposal-data)) ERR_VOTING_NOT_ENDED)
    
    ;; Check execution delay has passed
    (asserts! (>= stacks-block-height (+ (get end-block proposal-data) EXECUTION_DELAY)) ERR_VOTING_NOT_ENDED)
    
    ;; Check quorum requirement
    (asserts! (>= total-votes (var-get quorum-requirement)) ERR_QUORUM_NOT_MET)
    
    ;; Check proposal passed (more votes for than against)
    (asserts! (> votes-for votes-against) ERR_PROPOSAL_REJECTED)
    
    ;; Execute proposal based on type
    (let (
      (execution-result (execute-proposal-action proposal-data))
    )
      ;; Mark proposal as executed
      (map-set proposals
        { proposal-id: proposal-id }
        (merge proposal-data
               {
                 executed: true,
                 execution-block: (some stacks-block-height),
                 status: "executed"
               })
      )
      
      execution-result
    )
  )
)

;; Read-only Functions

;; Get member information
(define-read-only (get-member-info (member principal))
  (map-get? member-registry { member: member })
)

;; Get proposal information
(define-read-only (get-proposal-info (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

;; Get vote information
(define-read-only (get-vote-info (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get delegation information
(define-read-only (get-delegation-info (delegator principal) (delegate principal))
  (map-get? delegations { delegator: delegator, delegate: delegate })
)

;; Get member's total voting power (including delegated tokens)
(define-read-only (get-member-voting-power (member principal))
  (match (map-get? member-registry { member: member })
    member-data (- (get governance-tokens member-data) (get delegated-tokens member-data))
    u0
  )
)

;; Get governance summary statistics
(define-read-only (get-governance-summary)
  {
    total-governance-tokens: (var-get total-governance-tokens),
    treasury-balance: (var-get treasury-balance),
    governance-active: (var-get governance-active),
    next-proposal-id: (var-get next-proposal-id),
    proposal-threshold: (var-get proposal-threshold),
    voting-period: (var-get voting-period),
    quorum-requirement: (var-get quorum-requirement)
  }
)

;; Check if proposal can be executed
(define-read-only (can-execute-proposal (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal-data
    {
      proposal-exists: true,
      voting-ended: (>= stacks-block-height (get end-block proposal-data)),
      execution-delay-passed: (>= stacks-block-height (+ (get end-block proposal-data) EXECUTION_DELAY)),
      quorum-met: (>= (get total-votes proposal-data) (var-get quorum-requirement)),
      proposal-passed: (> (get votes-for proposal-data) (get votes-against proposal-data)),
      already-executed: (get executed proposal-data)
    }
    {
      proposal-exists: false,
      voting-ended: false,
      execution-delay-passed: false,
      quorum-met: false,
      proposal-passed: false,
      already-executed: false
    }
  )
)

;; Get active proposals (simplified - returns next few proposal IDs)
(define-read-only (get-active-proposals)
  {
    next-proposal-id: (var-get next-proposal-id),
    governance-active: (var-get governance-active)
  }
)

;; Private Functions

;; Execute proposal action based on type
(define-private (execute-proposal-action (proposal-data (tuple 
  (proposer principal) (title (string-ascii 100)) (description (string-ascii 500))
  (proposal-type (string-ascii 20)) (target-contract (optional principal))
  (target-function (optional (string-ascii 50))) (parameters (optional (string-ascii 200)))
  (amount uint) (recipient (optional principal)) (votes-for uint) (votes-against uint)
  (total-votes uint) (start-block uint) (end-block uint) (executed bool)
  (execution-block (optional uint)) (status (string-ascii 20)))))
  (let (
    (proposal-type (get proposal-type proposal-data))
  )
    (if (is-eq proposal-type PROPOSAL_TYPE_TREASURY)
      (execute-treasury-proposal (get amount proposal-data) (get recipient proposal-data))
      (if (is-eq proposal-type PROPOSAL_TYPE_PARAMETER)
        (execute-parameter-proposal proposal-data)
        (ok true) ;; For other proposal types, just mark as executed
      )
    )
  )
)

;; Execute treasury proposal
(define-private (execute-treasury-proposal (amount uint) (recipient (optional principal)))
  (let (
    (current-balance (var-get treasury-balance))
  )
    ;; Check treasury has sufficient funds
    (asserts! (>= current-balance amount) ERR_TREASURY_INSUFFICIENT)
    
    ;; For now, just update treasury balance (in real implementation, would transfer tokens)
    (var-set treasury-balance (- current-balance amount))
    
    ;; Record transaction
    (map-set treasury-transactions
      { transaction-id: (var-get next-transaction-id) }
      {
        proposal-id: u0, ;; Would be passed in real implementation
        recipient: (default-to tx-sender recipient),
        amount: amount,
        transaction-type: "withdrawal",
        executed-block: stacks-block-height,
        description: "Treasury proposal execution"
      }
    )
    
    (var-set next-transaction-id (+ (var-get next-transaction-id) u1))
    
    (ok true)
  )
)

;; Execute parameter change proposal
(define-private (execute-parameter-proposal (proposal-data (tuple 
  (proposer principal) (title (string-ascii 100)) (description (string-ascii 500))
  (proposal-type (string-ascii 20)) (target-contract (optional principal))
  (target-function (optional (string-ascii 50))) (parameters (optional (string-ascii 200)))
  (amount uint) (recipient (optional principal)) (votes-for uint) (votes-against uint)
  (total-votes uint) (start-block uint) (end-block uint) (executed bool)
  (execution-block (optional uint)) (status (string-ascii 20)))))
  (let (
    (new-value (get amount proposal-data)) ;; Using amount field for parameter value
  )
    ;; For demonstration, update quorum requirement if amount > 0
    (if (> new-value u0)
      (begin
        (var-set quorum-requirement new-value)
        (ok true)
      )
      (ok true)
    )
  )
)
