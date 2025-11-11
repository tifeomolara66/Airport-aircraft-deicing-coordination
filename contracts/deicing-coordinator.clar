;; Airport Aircraft Deicing Coordination Contract
;; Manages fluid inventory, truck deployment, aircraft treatments, and holdover time monitoring

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-insufficient-fluid (err u104))
(define-constant err-truck-unavailable (err u105))
(define-constant err-holdover-expired (err u106))
(define-constant err-unauthorized (err u107))

;; Fluid type constants
(define-constant fluid-type-i u1)
(define-constant fluid-type-ii u2)
(define-constant fluid-type-iii u3)
(define-constant fluid-type-iv u4)

;; Truck status constants
(define-constant truck-available u1)
(define-constant truck-deployed u2)
(define-constant truck-maintenance u3)

;; Data Variables
(define-data-var total-treatments uint u0)
(define-data-var total-trucks uint u0)
(define-data-var total-fluid-types uint u4)
(define-data-var min-inventory-threshold uint u500) ;; gallons

;; Data Maps

;; Fluid Inventory Storage
(define-map fluid-inventory
    { fluid-type: uint }
    {
        quantity: uint,
        temperature: int,
        concentration: uint,
        storage-location: (string-ascii 50),
        last-updated: uint
    }
)

;; Deicing Truck Registry
(define-map deicing-trucks
    { truck-id: uint }
    {
        truck-name: (string-ascii 50),
        fluid-capacity: uint,
        current-type-i: uint,
        current-type-ii: uint,
        current-type-iv: uint,
        status: uint,
        location: (string-ascii 50),
        operator: principal,
        last-service: uint
    }
)

;; Aircraft Treatment Records
(define-map treatment-records
    { treatment-id: uint }
    {
        aircraft-registration: (string-ascii 20),
        treatment-time: uint,
        truck-id: uint,
        fluid-type-used: uint,
        fluid-quantity: uint,
        temperature: int,
        precipitation-type: (string-ascii 20),
        holdover-time: uint,
        operator: principal,
        completed: bool
    }
)

;; Weather Conditions Log
(define-map weather-logs
    { timestamp: uint }
    {
        temperature: int,
        precipitation: (string-ascii 30),
        wind-speed: uint,
        visibility: uint,
        recorded-by: principal
    }
)

;; Operator Authorization
(define-map authorized-operators
    { operator: principal }
    { 
        name: (string-ascii 50),
        certification: (string-ascii 30),
        authorized: bool,
        authorized-at: uint
    }
)

;; Truck Assignment Tracking
(define-map active-assignments
    { truck-id: uint }
    {
        aircraft-registration: (string-ascii 20),
        assigned-at: uint,
        expected-completion: uint
    }
)

;; Read-only functions

(define-read-only (get-fluid-inventory (fluid-type uint))
    (map-get? fluid-inventory { fluid-type: fluid-type })
)

(define-read-only (get-truck-info (truck-id uint))
    (map-get? deicing-trucks { truck-id: truck-id })
)

(define-read-only (get-treatment-record (treatment-id uint))
    (map-get? treatment-records { treatment-id: treatment-id })
)

(define-read-only (get-weather-log (timestamp uint))
    (map-get? weather-logs { timestamp: timestamp })
)

(define-read-only (is-operator-authorized (operator principal))
    (match (map-get? authorized-operators { operator: operator })
        auth-data (get authorized auth-data)
        false
    )
)

(define-read-only (get-active-assignment (truck-id uint))
    (map-get? active-assignments { truck-id: truck-id })
)

(define-read-only (get-total-treatments)
    (ok (var-get total-treatments))
)

(define-read-only (get-total-trucks)
    (ok (var-get total-trucks))
)

(define-read-only (check-fluid-level-alert (fluid-type uint))
    (match (get-fluid-inventory fluid-type)
        inventory-data 
            (ok (< (get quantity inventory-data) (var-get min-inventory-threshold)))
        (ok false)
    )
)

;; Public functions

;; Initialize fluid inventory
(define-public (initialize-fluid-inventory (fluid-type uint) (quantity uint) (temperature int) 
                                           (concentration uint) (location (string-ascii 50)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (and (>= fluid-type fluid-type-i) (<= fluid-type fluid-type-iv)) err-invalid-input)
        (asserts! (> quantity u0) err-invalid-input)
        (ok (map-set fluid-inventory
            { fluid-type: fluid-type }
            {
                quantity: quantity,
                temperature: temperature,
                concentration: concentration,
                storage-location: location,
                last-updated: block-height
            }
        ))
    )
)

;; Update fluid inventory
(define-public (update-fluid-quantity (fluid-type uint) (quantity-change int))
    (let
        (
            (current-inventory (unwrap! (get-fluid-inventory fluid-type) err-not-found))
            (current-quantity (get quantity current-inventory))
            (new-quantity (if (>= quantity-change 0)
                            (+ current-quantity (to-uint quantity-change))
                            (if (>= current-quantity (to-uint (* quantity-change -1)))
                                (- current-quantity (to-uint (* quantity-change -1)))
                                u0
                            )
                         ))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set fluid-inventory
            { fluid-type: fluid-type }
            (merge current-inventory { 
                quantity: new-quantity,
                last-updated: block-height
            })
        ))
    )
)

;; Register a new deicing truck
(define-public (register-truck (truck-name (string-ascii 50)) (capacity uint) (location (string-ascii 50)))
    (let
        (
            (new-truck-id (+ (var-get total-trucks) u1))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> capacity u0) err-invalid-input)
        (map-set deicing-trucks
            { truck-id: new-truck-id }
            {
                truck-name: truck-name,
                fluid-capacity: capacity,
                current-type-i: u0,
                current-type-ii: u0,
                current-type-iv: u0,
                status: truck-available,
                location: location,
                operator: tx-sender,
                last-service: block-height
            }
        )
        (var-set total-trucks new-truck-id)
        (ok new-truck-id)
    )
)

;; Load fluid onto truck
(define-public (load-truck-fluid (truck-id uint) (fluid-type uint) (quantity uint))
    (let
        (
            (truck-data (unwrap! (get-truck-info truck-id) err-not-found))
            (fluid-data (unwrap! (get-fluid-inventory fluid-type) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (>= (get quantity fluid-data) quantity) err-insufficient-fluid)
        (asserts! (is-eq (get status truck-data) truck-available) err-truck-unavailable)
        
        ;; Update truck fluid levels based on type
        (if (is-eq fluid-type fluid-type-i)
            (map-set deicing-trucks { truck-id: truck-id }
                (merge truck-data { current-type-i: (+ (get current-type-i truck-data) quantity) }))
            (if (is-eq fluid-type fluid-type-ii)
                (map-set deicing-trucks { truck-id: truck-id }
                    (merge truck-data { current-type-ii: (+ (get current-type-ii truck-data) quantity) }))
                (map-set deicing-trucks { truck-id: truck-id }
                    (merge truck-data { current-type-iv: (+ (get current-type-iv truck-data) quantity) }))
            )
        )
        
        ;; Reduce inventory
        (try! (update-fluid-quantity fluid-type (- 0 (to-int quantity))))
        (ok true)
    )
)

;; Authorize operator
(define-public (authorize-operator (operator principal) (name (string-ascii 50)) (certification (string-ascii 30)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set authorized-operators
            { operator: operator }
            {
                name: name,
                certification: certification,
                authorized: true,
                authorized-at: block-height
            }
        ))
    )
)

;; Assign truck to aircraft
(define-public (assign-truck (truck-id uint) (aircraft-reg (string-ascii 20)) (expected-duration uint))
    (let
        (
            (truck-data (unwrap! (get-truck-info truck-id) err-not-found))
        )
        (asserts! (is-operator-authorized tx-sender) err-unauthorized)
        (asserts! (is-eq (get status truck-data) truck-available) err-truck-unavailable)
        
        ;; Update truck status
        (map-set deicing-trucks { truck-id: truck-id }
            (merge truck-data { status: truck-deployed })
        )
        
        ;; Record assignment
        (map-set active-assignments
            { truck-id: truck-id }
            {
                aircraft-registration: aircraft-reg,
                assigned-at: block-height,
                expected-completion: (+ block-height expected-duration)
            }
        )
        (ok true)
    )
)

;; Record aircraft treatment
(define-public (record-treatment (aircraft-reg (string-ascii 20)) (truck-id uint) (fluid-type uint) 
                                 (quantity uint) (temp int) (precip-type (string-ascii 20)) 
                                 (holdover-minutes uint))
    (let
        (
            (treatment-id (+ (var-get total-treatments) u1))
            (truck-data (unwrap! (get-truck-info truck-id) err-not-found))
        )
        (asserts! (is-operator-authorized tx-sender) err-unauthorized)
        (asserts! (is-eq (get status truck-data) truck-deployed) err-truck-unavailable)
        
        ;; Record treatment
        (map-set treatment-records
            { treatment-id: treatment-id }
            {
                aircraft-registration: aircraft-reg,
                treatment-time: block-height,
                truck-id: truck-id,
                fluid-type-used: fluid-type,
                fluid-quantity: quantity,
                temperature: temp,
                precipitation-type: precip-type,
                holdover-time: holdover-minutes,
                operator: tx-sender,
                completed: true
            }
        )
        
        ;; Update truck fluid levels
        (if (is-eq fluid-type fluid-type-i)
            (map-set deicing-trucks { truck-id: truck-id }
                (merge truck-data { 
                    current-type-i: (if (>= (get current-type-i truck-data) quantity)
                                      (- (get current-type-i truck-data) quantity)
                                      u0)
                }))
            (if (is-eq fluid-type fluid-type-ii)
                (map-set deicing-trucks { truck-id: truck-id }
                    (merge truck-data { 
                        current-type-ii: (if (>= (get current-type-ii truck-data) quantity)
                                           (- (get current-type-ii truck-data) quantity)
                                           u0)
                    }))
                (map-set deicing-trucks { truck-id: truck-id }
                    (merge truck-data { 
                        current-type-iv: (if (>= (get current-type-iv truck-data) quantity)
                                          (- (get current-type-iv truck-data) quantity)
                                          u0)
                    }))
            )
        )
        
        (var-set total-treatments treatment-id)
        (ok treatment-id)
    )
)

;; Complete truck assignment and make available
(define-public (complete-assignment (truck-id uint))
    (let
        (
            (truck-data (unwrap! (get-truck-info truck-id) err-not-found))
        )
        (asserts! (is-operator-authorized tx-sender) err-unauthorized)
        
        ;; Update truck to available
        (map-set deicing-trucks { truck-id: truck-id }
            (merge truck-data { status: truck-available })
        )
        
        ;; Clear assignment
        (map-delete active-assignments { truck-id: truck-id })
        (ok true)
    )
)

;; Log weather conditions
(define-public (log-weather (temp int) (precip (string-ascii 30)) (wind uint) (visibility uint))
    (begin
        (asserts! (is-operator-authorized tx-sender) err-unauthorized)
        (ok (map-set weather-logs
            { timestamp: block-height }
            {
                temperature: temp,
                precipitation: precip,
                wind-speed: wind,
                visibility: visibility,
                recorded-by: tx-sender
            }
        ))
    )
)

;; Update truck status (available, deployed, maintenance)
(define-public (update-truck-status (truck-id uint) (new-status uint))
    (let
        (
            (truck-data (unwrap! (get-truck-info truck-id) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (and (>= new-status truck-available) (<= new-status truck-maintenance)) err-invalid-input)
        (ok (map-set deicing-trucks { truck-id: truck-id }
            (merge truck-data { status: new-status })
        ))
    )
)

;; Set minimum inventory threshold
(define-public (set-min-threshold (new-threshold uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (var-set min-inventory-threshold new-threshold))
    )
)

