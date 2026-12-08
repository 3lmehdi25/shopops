# ShopOps — Restore Guide for New Learner Lab Sessions

Because AWS Academy Learner Lab sessions expire every ~4 hours (and `scripts/cleanup.sh` tears down all compute/LoadBalancers at the end of each session), use this guide to restore the entire ShopOps stack in ~15 minutes.

> **Persisted Across Sessions:** Your S3 Terraform state bucket (`shopops-tf-state-858956930459`), DynamoDB lock table (`shopops-tf-locks`), and S3 incidents archive (`shopops-incidents-858956930459`) remain in AWS.

---

## 1. Refresh AWS Credentials
1. Start the Learner Lab and click **AWS Details → AWS CLI → Show**.
2. Paste the new `[default]` block (`aws_access_key_id`, `aws_secret_access_key`, `aws_session_token`) into **`C:\Users\Mehdi\.aws\credentials`**.
3. Verify access:
   ```powershell
   aws sts get-caller-identity
   ```

---

## 2. Re-Provision AWS Infrastructure (`terraform/`)
```powershell
cd "c:\Users\Mehdi\Desktop\MASTER 2\devops\terraform"
terraform apply -auto-approve
```

Configure `kubectl` and set the IMDSv2 hop limit to `2` on the 2 new EKS worker nodes so `aws-ebs-csi-driver` and `carts` can read `LabRole`:
```powershell
aws eks update-kubeconfig --name eks-shopops --region us-east-1
$ids = aws ec2 describe-instances --region us-east-1 --filters "Name=tag:eks:cluster-name,Values=eks-shopops" "Name=instance-state-name,Values=running" --query "Reservations[].Instances[].InstanceId" --output text
foreach ($id in ($ids -split "\s+")) {
  if ($id) {
    aws ec2 modify-instance-metadata-options --region us-east-1 --instance-id $id --http-put-response-hop-limit 2 --http-tokens required
  }
}
kubectl rollout restart deployment/ebs-csi-controller -n kube-system
kubectl rollout status deployment/ebs-csi-controller -n kube-system --timeout=120s
```

---

## 3. Re-Deploy Microservices, Monitoring & HPA
```powershell
cd "c:\Users\Mehdi\Desktop\MASTER 2\devops"

# 1. Retail Store (5 microservices + DynamoDB carts)
kubectl create namespace retail --dry-run=client -o yaml | kubectl apply -f -
helm upgrade --install catalog ./src/catalog/chart -n retail --set app.persistence.provider=mysql --set mysql.create=true
helm upgrade --install carts ./src/cart/chart -n retail --set app.persistence.provider=dynamodb --set app.persistence.dynamodb.tableName=shopops-carts --set app.persistence.dynamodb.createTable=false --set dynamodb.create=false
helm upgrade --install orders ./src/orders/chart -n retail --set app.persistence.provider=postgres --set app.messaging.provider=rabbitmq --set postgresql.create=true --set rabbitmq.create=true
helm upgrade --install checkout ./src/checkout/chart -n retail --set app.persistence.provider=redis --set app.endpoints.orders=http://orders:80 --set redis.create=true
helm upgrade --install ui ./src/ui/chart -n retail --set service.type=LoadBalancer --set app.endpoints.catalog=http://catalog --set app.endpoints.carts=http://carts --set app.endpoints.checkout=http://checkout --set app.endpoints.orders=http://orders

# 2. Prometheus & Grafana (gp3 persistent storage + CrashLoopBackOff alert)
kubectl apply -f monitoring/gp3-storageclass.yaml
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack -n monitoring -f monitoring/values.yaml
kubectl apply -f monitoring/prometheus-rule.yaml

# 3. Metrics Server & HPA
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl apply -f k8s/ui-hpa.yaml
```

Get your live LoadBalancer URLs:
```powershell
kubectl get svc ui -n retail
kubectl get svc monitoring-grafana -n monitoring
```

---

## 4. Update Jenkins & GitHub Webhook
1. Get the new Jenkins URL and Webhook URL:
   ```powershell
   cd "c:\Users\Mehdi\Desktop\MASTER 2\devops\terraform"
   terraform output jenkins_url
   terraform output github_webhook_url
   ```
2. Update the **Payload URL** in GitHub → **Settings → Webhooks**.
3. Fetch the new Jenkins initial admin password via SSH:
   ```powershell
   ssh -i "$HOME\.ssh\labsuser.pem" ubuntu@<NEW_JENKINS_IP> "sudo cat /var/lib/jenkins/secrets/initialAdminPassword"
   ```
4. Unlock Jenkins at `http://<NEW_JENKINS_IP>:8080`, install suggested plugins, and create the `shopops-ui` Pipeline job pointing to `https://github.com/3lmehdi25/shopops.git` (`Jenkinsfile`).

---

## 5. Mandatory Cleanup Before Session Ends
```bash
bash scripts/cleanup.sh
```
