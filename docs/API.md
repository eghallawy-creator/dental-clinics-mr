# API v1 — development only

Protected endpoints require Authorization: Bearer TOKEN. clinic_id is taken only from the validated JWT; never accepted as user-provided tenant authorization.

| Route | Role |
| --- | --- |
| GET /health | Public |
| POST /api/v1/auth/login | Public, rate-limited |
| GET /api/v1/me | Any active user |
| GET /api/v1/staff | Owner |
| POST /api/v1/staff | Owner; five active accounts maximum |
| POST /api/v1/staff/{id}/deactivate | Owner; cannot disable self |
| GET /api/v1/patients | owner/dentist/assistant/reception |
| GET /api/v1/patients/{id} | owner/dentist/assistant/reception |
| POST /api/v1/patients | owner/dentist/reception |
| PUT /api/v1/patients/{id} | owner/dentist/reception |
| GET /api/v1/patients/{id}/visits | owner/dentist/assistant |
| POST /api/v1/visits | owner/dentist |
| GET/POST /api/v1/appointments | owner/dentist/reception |
| GET/POST /api/v1/invoices | owner/accountant/reception |
| POST /api/v1/payments | owner/accountant/reception |

Demo requests:
- POST /api/v1/auth/login: {"email":"demo@example.invalid","password":"YOUR_DEMO_PASSWORD"}
- POST /api/v1/patients: {"operationId":"5c14b85f-0260-4858-a4f5-eb4d076212e7","name":"SYNTHETIC","phone":null}
- POST /api/v1/staff: {"email":"dentist@example.invalid","name":"Demo Dentist","password":"YOUR_UNIQUE_TEST_PASSWORD","role":"dentist"}
- POST /api/v1/visits: {"patientId":"UUID","toothFdi":36,"note":"SYNTHETIC NOTE"}
- POST /api/v1/payments: {"invoiceId":"UUID","operationId":"UUID","amountMru":100,"method":"cash"}

Notes: No production provisioning or secure self-service signup, no true offline sync, no cross-clinic sharing, no audit-on-read, no refresh tokens. Do not use real patient data. Review all access and concurrent payment behavior before launch.
