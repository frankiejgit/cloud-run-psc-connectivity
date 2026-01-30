# Cloud Run with Private Service Connect (PSC)

This repository demonstrates how to deploy a Python FastAPI service on Cloud Run that securely connects to Google Cloud APIs (Cloud Storage, Vertex AI) via Private Service Connect (PSC) using Direct VPC Egress.

## Architecture

1.  **Cloud Run Service**: A Python FastAPI application containerized with Docker.
2.  **Network**: Custom VPC and Subnet.
3.  **Connectivity**: 
    *   **Direct VPC Egress**: Cloud Run routes all outbound traffic to the VPC.
    *   **Private Service Connect (PSC)**: A PSC Endpoint (Global Bundle) provides a private IP (10.1.0.1) for Google APIs.
    *   **DNS**: A Private DNS zone for `googleapis.com` routes traffic to the PSC IP.

## Current Status

The infrastructure and application were tested, and as of January 30 (2026), they are **fully deployed and operational**.
- **Connectivity Established**: Cloud Run successfully connects to Cloud Storage and Vertex AI via the Private Service Connect endpoint (`10.1.0.1`) using Direct VPC Egress.
- **Key Configuration**:
    - `private_ip_google_access = true` on the subnet was required for proper routing to the PSC Global Access IP.
    - A dedicated Service Account (`psc-demo-sa`) is used by Cloud Run with necessary IAM roles (`Storage Admin`, `Vertex AI User`).

## Step-by-Step Deployment

### 1. Set up Environment
Ensure you are authenticated and pointing to the correct project:
```bash
gcloud auth login
gcloud config set project [PROJECT_ID]
gcloud auth application-default login
```

### 2. Enable Required APIs
Enable the services required for the infrastructure and the application:
```bash
gcloud services enable \
    run.googleapis.com \
    artifactregistry.googleapis.com \
    compute.googleapis.com \
    dns.googleapis.com \
    servicenetworking.googleapis.com \
    aiplatform.googleapis.com \
    cloudbuild.googleapis.com
```

### 3. Deploy Base Infrastructure
Initialize and apply Terraform to create the network, PSC endpoint, and Artifact Registry:
```bash
cd terraform
terraform init
terraform apply -target=google_artifact_registry_repository.repo \
                -target=google_compute_network.vpc \
                -target=google_compute_subnetwork.subnet \
                -target=google_compute_global_address.psc_ip \
                -target=google_compute_global_forwarding_rule.psc_endpoint \
                -target=google_dns_managed_zone.googleapis_zone \
                -target=google_dns_record_set.googleapis_a \
                -target=google_dns_record_set.googleapis_cname
```

### 4. Build and Push the Application
Submit the build to Cloud Build (requires `roles/cloudbuild.builds.editor` and `roles/artifactregistry.writer`):
```bash
gcloud builds submit ../src --tag us-central1-docker.pkg.dev/[PROJECT_ID]/psc-demo-repo/app:latest --project [PROJECT_ID]
```

### 5. Deploy Cloud Run Service
Complete the deployment by applying the remaining Terraform resources (Cloud Run service):
```bash
cd ../terraform
terraform apply
```

## Testing Connectivity

Once deployed, use the `service_url` from the Terraform output. Note that unauthenticated access is disabled, so you must use an identity token:

```bash
SERVICE_URL=$(terraform output -raw service_url)
curl -H "Authorization: Bearer $(gcloud auth print-identity-token)" ${SERVICE_URL}/test-gcs
curl -H "Authorization: Bearer $(gcloud auth print-identity-token)" ${SERVICE_URL}/test-vertex
```

### Debugging Endpoints
- `GET /test-gcs`: Verifies connectivity to Cloud Storage via PSC and prints resolved IP.
- `GET /test-vertex`: Verifies connectivity to Vertex AI via PSC.
