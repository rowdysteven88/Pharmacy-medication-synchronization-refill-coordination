;; title: refill-synchronization-coordinator
;; version: 1.0.0
;; summary: Pharmacy medication synchronization and refill coordination system
;; description: Align refill dates, adjust fill quantities, coordinate with prescribers, schedule monthly pickups, and improve medication adherence

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-invalid-date (err u105))
(define-constant err-invalid-quantity (err u106))

;; Status constants
(define-constant sync-plan-draft u1)
(define-constant sync-plan-pending-approval u2)
(define-constant sync-plan-approved u3)
(define-constant sync-plan-active u4)
(define-constant sync-plan-completed u5)

(define-constant refill-scheduled u1)
(define-constant refill-ready u2)
(define-constant refill-picked-up u3)
(define-constant refill-missed u4)

(define-constant medication-active u1)
(define-constant medication-discontinued u2)
(define-constant medication-on-hold u3)

;; Data Variables
(define-data-var patient-id-nonce uint u0)
(define-data-var medication-id-nonce uint u0)
(define-data-var sync-plan-id-nonce uint u0)
(define-data-var refill-id-nonce uint u0)

;; Data Maps

;; Patient Profiles
(define-map patient-profiles
  { patient-id: uint }
  {
    patient-principal: principal,
    preferred-pickup-day: uint,
    current-sync-date: uint,
    enrolled-at: uint,
    total-medications: uint,
    total-refills: uint,
    adherence-score: uint
  }
)

;; Medications
(define-map medications
  { medication-id: uint }
  {
    patient-id: uint,
    medication-name: (string-ascii 200),
    prescriber: (string-ascii 200),
    days-supply: uint,
    refills-remaining: uint,
    last-filled: uint,
    next-refill-date: uint,
    status: uint,
    requires-sync-adjustment: bool
  }
)

;; Synchronization Plans
(define-map sync-plans
  { sync-plan-id: uint }
  {
    patient-id: uint,
    target-sync-date: uint,
    created-at: uint,
    approved-at: uint,
    status: uint,
    created-by: principal,
    medication-count: uint
  }
)

;; Refill Schedules
(define-map refill-schedules
  { refill-id: uint }
  {
    patient-id: uint,
    scheduled-date: uint,
    pickup-window-start: uint,
    pickup-window-end: uint,
    medications-count: uint,
    status: uint,
    completed-at: uint
  }
)

;; Medication Adjustments
(define-map medication-adjustments
  { medication-id: uint, sync-plan-id: uint }
  {
    original-quantity: uint,
    adjusted-quantity: uint,
    adjustment-reason: (string-ascii 300),
    prescriber-approved: bool,
    approved-at: uint
  }
)

;; Patient Lookup
(define-map patient-lookup
  { patient-principal: principal }
  { patient-id: uint }
)

;; Pharmacy Staff Authorization
(define-map pharmacy-staff
  { staff: principal }
  {
    role: (string-ascii 50),
    authorized-at: uint,
    is-active: bool
  }
)

;; Prescribers
(define-map prescribers
  { prescriber-id: principal }
  {
    name: (string-ascii 200),
    license-number: (string-ascii 100),
    registered-at: uint
  }
)

;; Public Functions

;; Authorize pharmacy staff
(define-public (authorize-staff (staff principal) (role (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set pharmacy-staff
      { staff: staff }
      { role: role, authorized-at: block-height, is-active: true }
    )
    (ok true)
  )
)

;; Register prescriber
(define-public (register-prescriber (prescriber principal) (name (string-ascii 200)) (license-number (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set prescribers
      { prescriber-id: prescriber }
      { name: name, license-number: license-number, registered-at: block-height }
    )
    (ok true)
  )
)

;; Enroll patient in sync program
(define-public (enroll-patient (patient principal) (preferred-pickup-day uint))
  (let
    (
      (new-patient-id (+ (var-get patient-id-nonce) u1))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    (asserts! (is-none (map-get? patient-lookup { patient-principal: patient })) err-already-exists)
    (asserts! (and (>= preferred-pickup-day u1) (<= preferred-pickup-day u31)) err-invalid-date)
    
    (map-set patient-profiles
      { patient-id: new-patient-id }
      {
        patient-principal: patient,
        preferred-pickup-day: preferred-pickup-day,
        current-sync-date: u0,
        enrolled-at: block-height,
        total-medications: u0,
        total-refills: u0,
        adherence-score: u100
      }
    )
    
    (map-set patient-lookup
      { patient-principal: patient }
      { patient-id: new-patient-id }
    )
    
    (var-set patient-id-nonce new-patient-id)
    (ok new-patient-id)
  )
)

;; Add medication to patient profile
(define-public (add-medication 
    (patient-id uint) 
    (medication-name (string-ascii 200))
    (prescriber (string-ascii 200))
    (days-supply uint)
    (refills-remaining uint))
  (let
    (
      (new-medication-id (+ (var-get medication-id-nonce) u1))
      (patient (unwrap! (map-get? patient-profiles { patient-id: patient-id }) err-not-found))
      (next-refill (+ block-height days-supply))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    (asserts! (> days-supply u0) err-invalid-quantity)
    
    (map-set medications
      { medication-id: new-medication-id }
      {
        patient-id: patient-id,
        medication-name: medication-name,
        prescriber: prescriber,
        days-supply: days-supply,
        refills-remaining: refills-remaining,
        last-filled: block-height,
        next-refill-date: next-refill,
        status: medication-active,
        requires-sync-adjustment: false
      }
    )
    
    (map-set patient-profiles
      { patient-id: patient-id }
      (merge patient { total-medications: (+ (get total-medications patient) u1) })
    )
    
    (var-set medication-id-nonce new-medication-id)
    (ok new-medication-id)
  )
)

;; Create synchronization plan
(define-public (create-sync-plan (patient-id uint) (target-sync-date uint))
  (let
    (
      (new-sync-plan-id (+ (var-get sync-plan-id-nonce) u1))
      (patient (unwrap! (map-get? patient-profiles { patient-id: patient-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    (asserts! (> target-sync-date block-height) err-invalid-date)
    
    (map-set sync-plans
      { sync-plan-id: new-sync-plan-id }
      {
        patient-id: patient-id,
        target-sync-date: target-sync-date,
        created-at: block-height,
        approved-at: u0,
        status: sync-plan-draft,
        created-by: tx-sender,
        medication-count: (get total-medications patient)
      }
    )
    
    (var-set sync-plan-id-nonce new-sync-plan-id)
    (ok new-sync-plan-id)
  )
)

;; Adjust medication quantity for synchronization
(define-public (adjust-medication-quantity 
    (medication-id uint)
    (sync-plan-id uint)
    (original-quantity uint)
    (adjusted-quantity uint)
    (adjustment-reason (string-ascii 300)))
  (let
    (
      (medication (unwrap! (map-get? medications { medication-id: medication-id }) err-not-found))
      (sync-plan (unwrap! (map-get? sync-plans { sync-plan-id: sync-plan-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    (asserts! (> adjusted-quantity u0) err-invalid-quantity)
    
    (map-set medication-adjustments
      { medication-id: medication-id, sync-plan-id: sync-plan-id }
      {
        original-quantity: original-quantity,
        adjusted-quantity: adjusted-quantity,
        adjustment-reason: adjustment-reason,
        prescriber-approved: false,
        approved-at: u0
      }
    )
    
    (map-set medications
      { medication-id: medication-id }
      (merge medication { requires-sync-adjustment: true })
    )
    
    (ok true)
  )
)

;; Approve partial fill (prescriber)
(define-public (approve-partial-fill (medication-id uint) (sync-plan-id uint))
  (let
    (
      (adjustment (unwrap! (map-get? medication-adjustments { medication-id: medication-id, sync-plan-id: sync-plan-id }) err-not-found))
    )
    (asserts! (is-some (map-get? prescribers { prescriber-id: tx-sender })) err-unauthorized)
    
    (map-set medication-adjustments
      { medication-id: medication-id, sync-plan-id: sync-plan-id }
      (merge adjustment { prescriber-approved: true, approved-at: block-height })
    )
    (ok true)
  )
)

;; Activate synchronization plan
(define-public (activate-sync-plan (sync-plan-id uint))
  (let
    (
      (sync-plan (unwrap! (map-get? sync-plans { sync-plan-id: sync-plan-id }) err-not-found))
      (patient (unwrap! (map-get? patient-profiles { patient-id: (get patient-id sync-plan) }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    (asserts! (is-eq (get status sync-plan) sync-plan-approved) err-invalid-status)
    
    (map-set sync-plans
      { sync-plan-id: sync-plan-id }
      (merge sync-plan { status: sync-plan-active, approved-at: block-height })
    )
    
    (map-set patient-profiles
      { patient-id: (get patient-id sync-plan) }
      (merge patient { current-sync-date: (get target-sync-date sync-plan) })
    )
    
    (ok true)
  )
)

;; Schedule monthly pickup
(define-public (schedule-monthly-pickup (patient-id uint) (scheduled-date uint))
  (let
    (
      (new-refill-id (+ (var-get refill-id-nonce) u1))
      (patient (unwrap! (map-get? patient-profiles { patient-id: patient-id }) err-not-found))
      (window-start scheduled-date)
      (window-end (+ scheduled-date u7))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    (asserts! (> scheduled-date block-height) err-invalid-date)
    
    (map-set refill-schedules
      { refill-id: new-refill-id }
      {
        patient-id: patient-id,
        scheduled-date: scheduled-date,
        pickup-window-start: window-start,
        pickup-window-end: window-end,
        medications-count: (get total-medications patient),
        status: refill-scheduled,
        completed-at: u0
      }
    )
    
    (var-set refill-id-nonce new-refill-id)
    (ok new-refill-id)
  )
)

;; Process refill pickup
(define-public (process-refill-pickup (refill-id uint))
  (let
    (
      (refill (unwrap! (map-get? refill-schedules { refill-id: refill-id }) err-not-found))
      (patient (unwrap! (map-get? patient-profiles { patient-id: (get patient-id refill) }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    (asserts! (is-eq (get status refill) refill-scheduled) err-invalid-status)
    
    (map-set refill-schedules
      { refill-id: refill-id }
      (merge refill { status: refill-picked-up, completed-at: block-height })
    )
    
    (map-set patient-profiles
      { patient-id: (get patient-id refill) }
      (merge patient { total-refills: (+ (get total-refills patient) u1) })
    )
    
    (ok true)
  )
)

;; Update medication status
(define-public (update-medication-status (medication-id uint) (new-status uint))
  (let
    (
      (medication (unwrap! (map-get? medications { medication-id: medication-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-some (map-get? pharmacy-staff { staff: tx-sender }))) err-unauthorized)
    
    (map-set medications
      { medication-id: medication-id }
      (merge medication { status: new-status })
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-patient-profile (patient-id uint))
  (map-get? patient-profiles { patient-id: patient-id })
)

(define-read-only (get-patient-id-by-principal (patient principal))
  (map-get? patient-lookup { patient-principal: patient })
)

(define-read-only (get-medication (medication-id uint))
  (map-get? medications { medication-id: medication-id })
)

(define-read-only (get-sync-plan (sync-plan-id uint))
  (map-get? sync-plans { sync-plan-id: sync-plan-id })
)

(define-read-only (get-refill-schedule (refill-id uint))
  (map-get? refill-schedules { refill-id: refill-id })
)

(define-read-only (get-medication-adjustment (medication-id uint) (sync-plan-id uint))
  (map-get? medication-adjustments { medication-id: medication-id, sync-plan-id: sync-plan-id })
)

(define-read-only (is-staff-authorized (staff principal))
  (match (map-get? pharmacy-staff { staff: staff })
    auth (get is-active auth)
    false
  )
)

(define-read-only (is-prescriber-registered (prescriber principal))
  (is-some (map-get? prescribers { prescriber-id: prescriber }))
)

(define-read-only (get-total-patients)
  (ok (var-get patient-id-nonce))
)

(define-read-only (get-total-medications)
  (ok (var-get medication-id-nonce))
)

(define-read-only (get-total-sync-plans)
  (ok (var-get sync-plan-id-nonce))
)
