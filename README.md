# ShopOps — Automated E-Commerce Platform on Amazon EKS (Learner Lab)

ShopOps is an end-to-end DevSecOps & Cloud platform deploying the 5-microservice AWS Retail Store sample application on **Amazon EKS** (`us-east-1`), adapted for **AWS Academy Learner Lab** (`LabRole`, zero NAT Gateways, and FinOps cost controls).

## Architecture Overview
- **Infrastructure as Code (`terraform/`):**
  - [main.tf](terraform/main.tf): VPC (`10.0.0.0/16`), 2 public subnets, IGW, 5 ECR repositories, DynamoDB tables (`shopops-carts` with `idx_global_customerId`, `shopops-incidents`), EKS cluster `eks-shopops` (v1.35, `LabRole`), `2x t3.medium` workers, and `aws-ebs-csi-driver`.
  - [jenkins.tf](terraform/jenkins.tf): Jenkins EC2 (`t3.small`, `LabInstanceProfile`) with Docker, Trivy, `kubectl`, and AWS CLI v2.
  - [monitoring_lambda.tf](terraform/monitoring_lambda.tf): CloudWatch node CPU (`> 75%`) alarm → SNS (`shopops-alerts`) → Python 3.12 Lambda (`LabRole`) → DynamoDB + S3 JSON archive.
- **CI/CD ([Jenkinsfile](Jenkinsfile)):** GitHub Webhook → Docker Build → Trivy Security Scan → Amazon ECR Push → `kubectl set image` & rollout verification.
- **Kubernetes & Resilience (`k8s/`, `monitoring/`):**
  - 5 microservices (`ui`, `catalog`, `carts`, `orders`, `checkout`) in `retail` namespace (`carts` backed by AWS DynamoDB).
  - `kube-prometheus-stack` in `monitoring` namespace with `gp3` EBS persistent volumes and `PodCrashLoopBackOff` `PrometheusRule`.
  - `HorizontalPodAutoscaler` (`2`–`5` replicas on `ui`).

## Quick Deployment
```bash
# 1. Provision AWS Foundation, Jenkins & Serverless Monitoring
cd terraform && terraform init && terraform apply -auto-approve

# 2. Configure kubectl
aws eks update-kubeconfig --name eks-shopops --region us-east-1

# 3. Deploy Retail Store Microservices (namespace: retail)
kubectl create namespace retail
helm upgrade --install catalog ./src/catalog/chart -n retail --set app.persistence.provider=mysql --set mysql.create=true
helm upgrade --install carts ./src/cart/chart -n retail --set app.persistence.provider=dynamodb --set app.persistence.dynamodb.tableName=shopops-carts --set app.persistence.dynamodb.createTable=false --set dynamodb.create=false
helm upgrade --install orders ./src/orders/chart -n retail --set app.persistence.provider=postgres --set app.messaging.provider=rabbitmq --set postgresql.create=true --set rabbitmq.create=true
helm upgrade --install checkout ./src/checkout/chart -n retail --set app.persistence.provider=redis --set app.endpoints.orders=http://orders:80 --set redis.create=true
helm upgrade --install ui ./src/ui/chart -n retail --set service.type=LoadBalancer --set app.endpoints.catalog=http://catalog --set app.endpoints.carts=http://carts --set app.endpoints.checkout=http://checkout --set app.endpoints.orders=http://orders

# 4. Deploy Prometheus & Grafana (namespace: monitoring)
kubectl apply -f monitoring/gp3-storageclass.yaml
kubectl create namespace monitoring
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack -n monitoring -f monitoring/values.yaml
kubectl apply -f monitoring/prometheus-rule.yaml

# 5. Enable HPA on UI
kubectl apply -f k8s/ui-hpa.yaml
```

## Mandatory FinOps Cleanup
Before closing every 4-hour Learner Lab session:
```bash
bash scripts/cleanup.sh
```
