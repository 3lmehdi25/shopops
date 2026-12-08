# Blameless Post-Mortem: ShopOps Incidents & Resilience Validation

**Date:** 2026-12-08  
**Author:** Mehdi Ghezghouz  
**Environment:** Amazon EKS (`eks-shopops`, v1.35, `us-east-1`), AWS Academy Learner Lab  
**Severity:** SEV-2 (Simulated Production Incident & Infrastructure Readiness)

---

## 1. Executive Summary
During the ShopOps platform deployment and resilience validation, two real infrastructure issues and two simulated failure scenarios were observed and resolved:
1. **IMDSv2 Hop Limit Blocking `aws-ebs-csi-driver`:** EKS managed node groups defaulted to `HttpPutResponseHopLimit = 1`, preventing `ebs-csi-controller` pods from retrieving `LabRole` credentials.
2. **Missing DynamoDB Global Secondary Index (`idx_global_customerId`):** The `carts` microservice failed startup checks against `shopops-carts` until the `customerId` GSI was provisioned.
3. **Simulated `PodCrashLoopBackOff` & High Node CPU (`> 75%`):** Validated end-to-end alerting across Prometheus (`PrometheusRule`), CloudWatch, SNS, Python Lambda, DynamoDB (`shopops-incidents`), and S3.

---

## 2. Timeline (UTC)
| Time | Event |
| :--- | :--- |
| `10:21` | `ebs-csi-controller` entered `CrashLoopBackOff` due to EC2 IMDSv2 `401` errors. |
| `10:23` | Updated `HttpPutResponseHopLimit` to `2` on both `t3.medium` worker nodes and restarted `ebs-csi-controller`; `aws-ebs-csi-driver` became healthy. |
| `10:31` | `carts` pod failed readiness because `shopops-carts` lacked `idx_global_customerId`. |
| `10:41` | Added `idx_global_customerId` GSI via Terraform; `carts` rolled out `1/1 Running` and `/home` recovered from HTTP `500`. |
| `10:51` | Triggered CloudWatch alarm `shopops-eks-node-high-cpu` → SNS `shopops-alerts` → Lambda `shopops-incident-remediation` archived incident `44387c1c-6ad5-477f-9674-82f6b88372ab` to DynamoDB & S3. |
| `11:00` | Validated `PodCrashLoopBackOff` PrometheusRule, HPA autoscaling (`2–5` replicas), and rolling update + rollback on `ui`. |

---

## 3. Root Causes & Contributing Factors
- **IMDSv2 Hop Limit:** Containers run one network hop behind the EC2 host; a hop limit of `1` drops metadata requests from pods.
- **Schema Coupling:** The `retail-store-sample-cart` Spring Boot service requires a `customerId` GSI (`idx_global_customerId`) in addition to the `id` hash key.
- **Learner Lab Constraints:** SCP restrictions (`s3:GetBucketObjectLockConfiguration`) and `LabRole` reuse required adapting Terraform state and IAM configurations.

---

## 4. Action Items & Preventive Controls
| Action | Owner | Status |
| :--- | :--- | :--- |
| Enforce `http_put_response_hop_limit = 2` in EKS Launch Templates | Platform / IaC | Documented |
| Define `idx_global_customerId` GSI directly in `terraform/main.tf` | Platform / IaC | Completed |
| Maintain automated incident archival (CloudWatch → SNS → Lambda → DynamoDB/S3) | SRE / Observability | Completed |
| Execute `scripts/cleanup.sh` before every 4-hour Learner Lab session end | FinOps | Enforced |
