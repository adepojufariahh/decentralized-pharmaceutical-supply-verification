;; Temperature Control Monitor Contract
;; Monitor pharmaceutical temperature controls and storage conditions
;; Track cold chain requirements, ensure medication efficacy, alert to temperature breaches, and maintain drug quality

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-SHIPMENT-NOT-FOUND (err u201))
(define-constant ERR-INVALID-TEMPERATURE (err u202))
(define-constant ERR-ALREADY-EXISTS (err u203))
(define-constant ERR-TEMPERATURE-BREACH (err u204))
(define-constant ERR-INVALID-DURATION (err u205))

;; Temperature thresholds (in celsius * 10 for decimal precision)
(define-constant MIN-COLD-CHAIN-TEMP 20)  ;; 2.0C
(define-constant MAX-COLD-CHAIN-TEMP 80)  ;; 8.0C
(define-constant MIN-ROOM-TEMP 150)       ;; 15.0C
(define-constant MAX-ROOM-TEMP 300)       ;; 30.0C

;; Data Variables
(define-data-var shipment-id-counter uint u0)
(define-data-var reading-id-counter uint u0)
(define-data-var alert-id-counter uint u0)

;; Data Maps
(define-map shipments
  { shipment-id: uint }
  {
    drug-id: uint,
    origin: (string-ascii 100),
    destination: (string-ascii 100),
    start-time: uint,
    expected-end-time: uint,
    actual-end-time: (optional uint),
    min-temp-required: uint,
    max-temp-required: uint,
    status: (string-ascii 50),
    shipper: principal,
    receiver: (optional principal),
    is-active: bool,
    compliance-status: bool
  }
)

(define-map temperature-readings
  { reading-id: uint }
  {
    shipment-id: uint,
    temperature: uint,
    humidity: uint,
    timestamp: uint,
    location: (string-ascii 100),
    sensor-id: (string-ascii 50),
    recorded-by: principal,
    is-compliant: bool
  }
)

(define-map temperature-requirements
  { drug-id: uint }
  {
    min-temp: uint,
    max-temp: uint,
    max-exposure-time: uint,
    storage-type: (string-ascii 50),
    special-handling: (string-ascii 200),
    set-by: principal,
    last-updated: uint
  }
)

(define-map temperature-alerts
  { alert-id: uint }
  {
    shipment-id: uint,
    alert-type: (string-ascii 50),
    severity: (string-ascii 20),
    temperature: uint,
    threshold-violated: uint,
    duration: uint,
    timestamp: uint,
    location: (string-ascii 100),
    acknowledged: bool,
    resolved: bool
  }
)

(define-map authorized-monitors
  { monitor: principal }
  { is-authorized: bool }
)

(define-map shipment-summary
  { shipment-id: uint }
  {
    total-readings: uint,
    breaches-count: uint,
    avg-temperature: uint,
    min-recorded-temp: uint,
    max-recorded-temp: uint,
    compliance-percentage: uint,
    last-updated: uint
  }
)

;; Private Functions
(define-private (is-authorized-monitor (monitor principal))
  (default-to false (get is-authorized (map-get? authorized-monitors { monitor: monitor })))
)

(define-private (increment-shipment-id)
  (let ((current-id (var-get shipment-id-counter)))
    (var-set shipment-id-counter (+ current-id u1))
    current-id
  )
)

(define-private (increment-reading-id)
  (let ((current-id (var-get reading-id-counter)))
    (var-set reading-id-counter (+ current-id u1))
    current-id
  )
)

(define-private (increment-alert-id)
  (let ((current-id (var-get alert-id-counter)))
    (var-set alert-id-counter (+ current-id u1))
    current-id
  )
)

(define-private (check-temperature-compliance (temp uint) (min-temp uint) (max-temp uint))
  (and (>= temp min-temp) (<= temp max-temp))
)

(define-private (calculate-breach-severity (temp uint) (min-temp uint) (max-temp uint))
  (if (< temp min-temp)
    (if (< temp (- min-temp u50)) "critical" "high")
    (if (> temp (+ max-temp u50)) "critical" "high")
  )
)

;; Public Functions

;; Set temperature requirements for a drug
(define-public (set-temperature-requirements
    (drug-id uint)
    (min-temp uint)
    (max-temp uint)
    (max-exposure-time uint)
    (storage-type (string-ascii 50))
    (special-handling (string-ascii 200))
  )
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-authorized-monitor tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (< min-temp max-temp) ERR-INVALID-TEMPERATURE)
    (map-set temperature-requirements
      { drug-id: drug-id }
      {
        min-temp: min-temp,
        max-temp: max-temp,
        max-exposure-time: max-exposure-time,
        storage-type: storage-type,
        special-handling: special-handling,
        set-by: tx-sender,
        last-updated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Create a new temperature-monitored shipment
(define-public (create-shipment
    (drug-id uint)
    (origin (string-ascii 100))
    (destination (string-ascii 100))
    (expected-duration uint)
    (receiver principal)
  )
  (let (
    (new-shipment-id (increment-shipment-id))
    (temp-req (map-get? temperature-requirements { drug-id: drug-id }))
  )
    (match temp-req
      requirements
      (begin
        (map-set shipments
          { shipment-id: new-shipment-id }
          {
            drug-id: drug-id,
            origin: origin,
            destination: destination,
            start-time: stacks-block-height,
            expected-end-time: (+ stacks-block-height expected-duration),
            actual-end-time: none,
            min-temp-required: (get min-temp requirements),
            max-temp-required: (get max-temp requirements),
            status: "in-transit",
            shipper: tx-sender,
            receiver: (some receiver),
            is-active: true,
            compliance-status: true
          }
        )
        (map-set shipment-summary
          { shipment-id: new-shipment-id }
          {
            total-readings: u0,
            breaches-count: u0,
            avg-temperature: u0,
            min-recorded-temp: u999,
            max-recorded-temp: u0,
            compliance-percentage: u100,
            last-updated: stacks-block-height
          }
        )
        (ok new-shipment-id)
      )
      ERR-SHIPMENT-NOT-FOUND
    )
  )
)

;; Record temperature reading
(define-public (record-temperature
    (shipment-id uint)
    (temperature uint)
    (humidity uint)
    (location (string-ascii 100))
    (sensor-id (string-ascii 50))
  )
  (let (
    (reading-id (increment-reading-id))
    (shipment-info (map-get? shipments { shipment-id: shipment-id }))
  )
    (match shipment-info
      shipment
      (let (
        (min-temp (get min-temp-required shipment))
        (max-temp (get max-temp-required shipment))
        (is-compliant (check-temperature-compliance temperature min-temp max-temp))
      )
        ;; Record the temperature reading
        (map-set temperature-readings
          { reading-id: reading-id }
          {
            shipment-id: shipment-id,
            temperature: temperature,
            humidity: humidity,
            timestamp: stacks-block-height,
            location: location,
            sensor-id: sensor-id,
            recorded-by: tx-sender,
            is-compliant: is-compliant
          }
        )
        
        ;; Update shipment summary
        (match (map-get? shipment-summary { shipment-id: shipment-id })
          summary
          (let (
            (new-total (+ (get total-readings summary) u1))
            (new-breaches (if is-compliant (get breaches-count summary) (+ (get breaches-count summary) u1)))
            (new-min-temp (if (< temperature (get min-recorded-temp summary)) temperature (get min-recorded-temp summary)))
            (new-max-temp (if (> temperature (get max-recorded-temp summary)) temperature (get max-recorded-temp summary)))
            (compliance-pct (/ (* (- new-total new-breaches) u100) new-total))
          )
            (map-set shipment-summary
              { shipment-id: shipment-id }
              {
                total-readings: new-total,
                breaches-count: new-breaches,
                avg-temperature: (/ (+ (* (get avg-temperature summary) (get total-readings summary)) temperature) new-total),
                min-recorded-temp: new-min-temp,
                max-recorded-temp: new-max-temp,
                compliance-percentage: compliance-pct,
                last-updated: stacks-block-height
              }
            )
          )
          true
        )
        
        ;; Create alert if temperature breach detected
        (if (not is-compliant)
          (let ((alert-id (increment-alert-id)))
            (map-set temperature-alerts
              { alert-id: alert-id }
              {
                shipment-id: shipment-id,
                alert-type: "temperature-breach",
                severity: (calculate-breach-severity temperature min-temp max-temp),
                temperature: temperature,
                threshold-violated: (if (< temperature min-temp) min-temp max-temp),
                duration: u1,
                timestamp: stacks-block-height,
                location: location,
                acknowledged: false,
                resolved: false
              }
            )
            (ok { reading-id: reading-id, alert-generated: true, alert-id: alert-id })
          )
          (ok { reading-id: reading-id, alert-generated: false, alert-id: u0 })
        )
      )
      ERR-SHIPMENT-NOT-FOUND
    )
  )
)

;; Complete shipment
(define-public (complete-shipment (shipment-id uint))
  (match (map-get? shipments { shipment-id: shipment-id })
    shipment-info
    (begin
      (asserts! (or (is-eq tx-sender (get shipper shipment-info)) 
                    (is-eq (some tx-sender) (get receiver shipment-info))) ERR-NOT-AUTHORIZED)
      (map-set shipments
        { shipment-id: shipment-id }
        (merge shipment-info {
          actual-end-time: (some stacks-block-height),
          status: "delivered",
          is-active: false
        })
      )
      (ok true)
    )
    ERR-SHIPMENT-NOT-FOUND
  )
)

;; Acknowledge temperature alert
(define-public (acknowledge-alert (alert-id uint))
  (match (map-get? temperature-alerts { alert-id: alert-id })
    alert-info
    (begin
      (map-set temperature-alerts
        { alert-id: alert-id }
        (merge alert-info { acknowledged: true })
      )
      (ok true)
    )
    ERR-SHIPMENT-NOT-FOUND
  )
)

;; Authorize temperature monitor
(define-public (authorize-monitor (monitor principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-monitors
      { monitor: monitor }
      { is-authorized: true }
    )
    (ok true)
  )
)

;; Read-only functions

;; Get shipment information
(define-read-only (get-shipment-info (shipment-id uint))
  (map-get? shipments { shipment-id: shipment-id })
)

;; Get temperature reading
(define-read-only (get-temperature-reading (reading-id uint))
  (map-get? temperature-readings { reading-id: reading-id })
)

;; Get temperature requirements
(define-read-only (get-temperature-requirements (drug-id uint))
  (map-get? temperature-requirements { drug-id: drug-id })
)

;; Get temperature alert
(define-read-only (get-temperature-alert (alert-id uint))
  (map-get? temperature-alerts { alert-id: alert-id })
)

;; Get shipment summary
(define-read-only (get-shipment-summary (shipment-id uint))
  (map-get? shipment-summary { shipment-id: shipment-id })
)

;; Check compliance status
(define-read-only (check-compliance (shipment-id uint))
  (match (map-get? shipment-summary { shipment-id: shipment-id })
    summary (get compliance-percentage summary)
    u0
  )
)

;; Get temperature history for shipment
(define-read-only (get-temperature-history (shipment-id uint))
  (map-get? shipment-summary { shipment-id: shipment-id })
)

;; Get counters
(define-read-only (get-shipment-counter)
  (var-get shipment-id-counter)
)

(define-read-only (get-reading-counter)
  (var-get reading-id-counter)
)

(define-read-only (get-alert-counter)
  (var-get alert-id-counter)
)
