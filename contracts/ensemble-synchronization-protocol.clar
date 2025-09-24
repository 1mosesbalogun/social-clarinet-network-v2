;; title: ensemble-synchronization-protocol
;; version: 1.0.0
;; summary: Manages latency compensation, tempo synchronization, and pitch matching for clarinet ensembles
;; description: This contract handles the technical coordination required for synchronized clarinet performances across different locations

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_SESSION (err u101))
(define-constant ERR_SESSION_FULL (err u102))
(define-constant ERR_PLAYER_NOT_FOUND (err u103))
(define-constant ERR_INVALID_TEMPO (err u104))
(define-constant ERR_INVALID_PITCH (err u105))
(define-constant ERR_SESSION_NOT_ACTIVE (err u106))
(define-constant ERR_ALREADY_SYNCHRONIZED (err u107))

(define-constant MAX_PLAYERS_PER_SESSION u8)
(define-constant MIN_TEMPO u60)
(define-constant MAX_TEMPO u200)
(define-constant SYNC_TOLERANCE u10) ;; milliseconds
(define-constant BASE_LATENCY u50) ;; base network latency in ms

;; Data Variables
(define-data-var session-counter uint u0)
(define-data-var global-sync-status bool false)

;; Data Maps
(define-map ensemble-sessions
  { session-id: uint }
  {
    conductor: principal,
    players: (list 8 principal),
    tempo: uint,
    key-signature: (string-ascii 4),
    time-signature: (string-ascii 4),
    session-status: (string-ascii 10),
    created-at: uint,
    max-players: uint
  }
)

(define-map player-sync-data
  { session-id: uint, player: principal }
  {
    latency-ms: uint,
    pitch-adjustment: int,
    sync-status: bool,
    last-heartbeat: uint,
    audio-buffer-size: uint,
    connection-quality: uint
  }
)

(define-map session-metrics
  { session-id: uint }
  {
    avg-latency: uint,
    sync-accuracy: uint,
    total-corrections: uint,
    session-duration: uint,
    performance-score: uint
  }
)

(define-map tempo-adjustments
  { session-id: uint, timestamp: uint }
  {
    old-tempo: uint,
    new-tempo: uint,
    adjustment-reason: (string-ascii 50),
    applied-by: principal
  }
)

;; Public Functions

;; Create a new ensemble session
(define-public (create-session (tempo uint) (key-sig (string-ascii 4)) (time-sig (string-ascii 4)) (max-players uint))
  (let
    (
      (session-id (+ (var-get session-counter) u1))
      (current-block-height stacks-block-height)
    )
    (asserts! (and (>= tempo MIN_TEMPO) (<= tempo MAX_TEMPO)) ERR_INVALID_TEMPO)
    (asserts! (<= max-players MAX_PLAYERS_PER_SESSION) ERR_SESSION_FULL)
    
    (map-set ensemble-sessions
      { session-id: session-id }
      {
        conductor: tx-sender,
        players: (list),
        tempo: tempo,
        key-signature: key-sig,
        time-signature: time-sig,
        session-status: "waiting",
        created-at: current-block-height,
        max-players: max-players
      }
    )
    
    (var-set session-counter session-id)
    (ok session-id)
  )
)

;; Join an ensemble session
(define-public (join-session (session-id uint) (latency-ms uint) (buffer-size uint))
  (let
    (
      (session (unwrap! (map-get? ensemble-sessions { session-id: session-id }) ERR_INVALID_SESSION))
      (current-players (get players session))
      (max-allowed (get max-players session))
    )
    (asserts! (< (len current-players) max-allowed) ERR_SESSION_FULL)
    (asserts! (is-eq (get session-status session) "waiting") ERR_SESSION_NOT_ACTIVE)
    
    ;; Add player to session
    (map-set ensemble-sessions
      { session-id: session-id }
      (merge session {
        players: (unwrap! (as-max-len? (append current-players tx-sender) u8) ERR_SESSION_FULL)
      })
    )
    
    ;; Initialize player sync data
    (map-set player-sync-data
      { session-id: session-id, player: tx-sender }
      {
        latency-ms: latency-ms,
        pitch-adjustment: 0,
        sync-status: false,
        last-heartbeat: stacks-block-height,
        audio-buffer-size: buffer-size,
        connection-quality: u100
      }
    )
    
    (ok true)
  )
)

;; Update player synchronization status
(define-public (update-sync-status (session-id uint) (new-latency uint) (pitch-adj int))
  (let
    (
      (session (unwrap! (map-get? ensemble-sessions { session-id: session-id }) ERR_INVALID_SESSION))
      (sync-data (unwrap! (map-get? player-sync-data { session-id: session-id, player: tx-sender }) ERR_PLAYER_NOT_FOUND))
    )
    (asserts! (is-some (index-of (get players session) tx-sender)) ERR_PLAYER_NOT_FOUND)
    
    (map-set player-sync-data
      { session-id: session-id, player: tx-sender }
      (merge sync-data {
        latency-ms: new-latency,
        pitch-adjustment: pitch-adj,
        last-heartbeat: stacks-block-height,
        sync-status: (<= new-latency (+ BASE_LATENCY SYNC_TOLERANCE))
      })
    )
    
    (ok true)
  )
)

;; Start synchronized session
(define-public (start-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? ensemble-sessions { session-id: session-id }) ERR_INVALID_SESSION))
    )
    (asserts! (is-eq (get conductor session) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (> (len (get players session)) u0) ERR_INVALID_SESSION)
    
    (map-set ensemble-sessions
      { session-id: session-id }
      (merge session {
        session-status: "active"
      })
    )
    
    ;; Initialize session metrics
    (map-set session-metrics
      { session-id: session-id }
      {
        avg-latency: u0,
        sync-accuracy: u100,
        total-corrections: u0,
        session-duration: u0,
        performance-score: u0
      }
    )
    
    (ok true)
  )
)

;; Adjust session tempo
(define-public (adjust-tempo (session-id uint) (new-tempo uint) (reason (string-ascii 50)))
  (let
    (
      (session (unwrap! (map-get? ensemble-sessions { session-id: session-id }) ERR_INVALID_SESSION))
      (old-tempo (get tempo session))
    )
    (asserts! (is-eq (get conductor session) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get session-status session) "active") ERR_SESSION_NOT_ACTIVE)
    (asserts! (and (>= new-tempo MIN_TEMPO) (<= new-tempo MAX_TEMPO)) ERR_INVALID_TEMPO)
    
    ;; Update session tempo
    (map-set ensemble-sessions
      { session-id: session-id }
      (merge session {
        tempo: new-tempo
      })
    )
    
    ;; Record tempo adjustment
    (map-set tempo-adjustments
      { session-id: session-id, timestamp: stacks-block-height }
      {
        old-tempo: old-tempo,
        new-tempo: new-tempo,
        adjustment-reason: reason,
        applied-by: tx-sender
      }
    )
    
    (ok true)
  )
)

;; End session and calculate final metrics
(define-public (end-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? ensemble-sessions { session-id: session-id }) ERR_INVALID_SESSION))
      (metrics (unwrap! (map-get? session-metrics { session-id: session-id }) ERR_INVALID_SESSION))
    )
    (asserts! (is-eq (get conductor session) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get session-status session) "active") ERR_SESSION_NOT_ACTIVE)
    
    (map-set ensemble-sessions
      { session-id: session-id }
      (merge session {
        session-status: "completed"
      })
    )
    
    ;; Calculate final performance score
    (let
      (
        (duration (- stacks-block-height (get created-at session)))
        (performance-score (calculate-performance-score session-id))
      )
      (map-set session-metrics
        { session-id: session-id }
        (merge metrics {
          session-duration: duration,
          performance-score: performance-score
        })
      )
    )
    
    (ok true)
  )
)

;; Read-only Functions

;; Get session details
(define-read-only (get-session (session-id uint))
  (map-get? ensemble-sessions { session-id: session-id })
)

;; Get player sync data
(define-read-only (get-player-sync (session-id uint) (player principal))
  (map-get? player-sync-data { session-id: session-id, player: player })
)

;; Get session metrics
(define-read-only (get-session-metrics (session-id uint))
  (map-get? session-metrics { session-id: session-id })
)

;; Calculate average latency for a session
(define-read-only (calculate-avg-latency (session-id uint))
  (let
    (
      (session (unwrap! (map-get? ensemble-sessions { session-id: session-id }) u0))
      (players (get players session))
      (result (fold calculate-player-latency players { session-id: session-id, total: u0, count: u0 }))
    )
    (if (> (get count result) u0)
      (/ (get total result) (get count result))
      u0
    )
  )
)

;; Check if session is synchronized
(define-read-only (is-session-synchronized (session-id uint))
  (let
    (
      (session (unwrap! (map-get? ensemble-sessions { session-id: session-id }) false))
      (players (get players session))
      (result (fold check-player-sync players { session-id: session-id, all-synced: true }))
    )
    (get all-synced result)
  )
)

;; Get current session count
(define-read-only (get-session-count)
  (var-get session-counter)
)

;; Private Functions

;; Helper function to calculate individual player latency
(define-private (calculate-player-latency (player principal) (acc { session-id: uint, total: uint, count: uint }))
  (let
    (
      (sync-data (map-get? player-sync-data { session-id: (get session-id acc), player: player }))
    )
    (match sync-data
      some-data {
        session-id: (get session-id acc),
        total: (+ (get total acc) (get latency-ms some-data)),
        count: (+ (get count acc) u1)
      }
      {
        session-id: (get session-id acc),
        total: (get total acc),
        count: (get count acc)
      }
    )
  )
)

;; Helper function to check if all players are synchronized
(define-private (check-player-sync (player principal) (acc { session-id: uint, all-synced: bool }))
  (let
    (
      (sync-data (map-get? player-sync-data { session-id: (get session-id acc), player: player }))
    )
    (match sync-data
      some-data {
        session-id: (get session-id acc),
        all-synced: (and (get all-synced acc) (get sync-status some-data))
      }
      {
        session-id: (get session-id acc),
        all-synced: false
      }
    )
  )
)

;; Calculate performance score based on sync accuracy and session metrics
(define-private (calculate-performance-score (session-id uint))
  (let
    (
      (metrics (unwrap! (map-get? session-metrics { session-id: session-id }) u0))
      (avg-latency (calculate-avg-latency session-id))
    )
    ;; Simple scoring algorithm: 100 - (avg-latency / 10) - (total-corrections * 2)
    (let
      (
        (latency-penalty (/ avg-latency u10))
        (corrections-penalty (* (get total-corrections metrics) u2))
      )
      (if (> (+ latency-penalty corrections-penalty) u100)
        u0
        (- u100 (+ latency-penalty corrections-penalty))
      )
    )
  )
)