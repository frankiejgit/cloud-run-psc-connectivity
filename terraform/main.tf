terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

variable "project_id" {
  description = "The Google Cloud project ID"
  type        = string
  default     = "appmod-debugging" 
}

variable "region" {
  description = "The Google Cloud region"
  type        = string
  default     = "us-central1"
}

variable "labels" {
  description = "Labels to apply to all resources"
  type        = map(string)
  default     = {
    env      = "demo"
    workload = "cloud-run-psc"
    managed-by = "terraform"
  }
}

# ------------------------------------------------------------------------------
# APIs
# ------------------------------------------------------------------------------
resource "google_project_service" "apis" {
  for_each = toset([
    "run.googleapis.com",
    "artifactregistry.googleapis.com",
    "compute.googleapis.com",
    "dns.googleapis.com",
    "servicenetworking.googleapis.com",
    "aiplatform.googleapis.com"
  ])
  service            = each.key
  disable_on_destroy = false
}

# ------------------------------------------------------------------------------
# Network (VPC & Subnet)
# ------------------------------------------------------------------------------
resource "google_compute_network" "vpc" {
  name                    = "psc-demo-vpc"
  auto_create_subnetworks = false
  depends_on              = [google_project_service.apis]
}

resource "google_compute_subnetwork" "subnet" {
  name                     = "psc-demo-subnet"
  ip_cidr_range            = "10.0.0.0/24"
  region                   = var.region
  network                  = google_compute_network.vpc.id
  private_ip_google_access = true
}

# ------------------------------------------------------------------------------
# Private Service Connect (PSC) for Google APIs
# ------------------------------------------------------------------------------
resource "google_compute_global_address" "psc_ip" {
  name         = "psc-google-apis-ip"
  address_type = "INTERNAL"
  purpose      = "PRIVATE_SERVICE_CONNECT"
  network      = google_compute_network.vpc.id
  address      = "10.1.0.1" # Arbitrary IP for the PSC endpoint
  labels       = var.labels
}

resource "google_compute_global_forwarding_rule" "psc_endpoint" {
  name                  = "pscgoogleapis"
  target                = "all-apis" # "all-apis" for global bundle, "vpc-sc" for restricted
  network               = google_compute_network.vpc.id
  ip_address            = google_compute_global_address.psc_ip.id
  load_balancing_scheme = ""
  labels                = var.labels
}

# ------------------------------------------------------------------------------
# Cloud DNS (Private Zone)
# ------------------------------------------------------------------------------
resource "google_dns_managed_zone" "googleapis_zone" {
  name        = "googleapis-com"
  dns_name    = "googleapis.com."
  visibility  = "private"
  description = "Private zone for googleapis.com pointing to PSC"
  labels      = var.labels

  private_visibility_config {
    networks {
      network_url = google_compute_network.vpc.id
    }
  }
}

resource "google_dns_record_set" "googleapis_a" {
  name         = "googleapis.com."
  managed_zone = google_dns_managed_zone.googleapis_zone.name
  type         = "A"
  ttl          = 300
  rrdatas      = [google_compute_global_address.psc_ip.address]
}

resource "google_dns_record_set" "googleapis_cname" {
  name         = "*.googleapis.com."
  managed_zone = google_dns_managed_zone.googleapis_zone.name
  type         = "CNAME"
  ttl          = 300
  rrdatas      = ["googleapis.com."]
}

# Also need gcr.io or pkg.dev if pulling images privately without public internet,
# but for this demo, Cloud Run pulls from AR. 
# Cloud Run Direct VPC Egress *outbound* calls will use the PSC path.

# ------------------------------------------------------------------------------
# Artifact Registry
# ------------------------------------------------------------------------------
resource "google_artifact_registry_repository" "repo" {
  location      = var.region
  repository_id = "psc-demo-repo"
  description   = "Docker repository for PSC demo"
  format        = "DOCKER"
  labels        = var.labels
  depends_on    = [google_project_service.apis]
}

# ------------------------------------------------------------------------------
# GCS Bucket (for testing)
# ------------------------------------------------------------------------------
resource "google_storage_bucket" "demo_bucket" {
  name                        = "${var.project_id}-psc-demo-bucket"
  location                    = var.region
  force_destroy               = true
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  labels                      = var.labels
}

# ------------------------------------------------------------------------------
# Service Account
# ------------------------------------------------------------------------------
resource "google_service_account" "app_sa" {
  account_id   = "psc-demo-sa"
  display_name = "PSC Demo Service Account"
}

resource "google_project_iam_member" "sa_storage" {
  project = var.project_id
  role    = "roles/storage.admin"
  member  = "serviceAccount:${google_service_account.app_sa.email}"
}

resource "google_project_iam_member" "sa_vertex" {
  project = var.project_id
  role    = "roles/aiplatform.user"
  member  = "serviceAccount:${google_service_account.app_sa.email}"
}

# ------------------------------------------------------------------------------
# Cloud Run Service
# ------------------------------------------------------------------------------
# Note: This assumes the image is already built and pushed. 
# We'll need a null_resource or separate step to build/push before apply, 
# or we use a placeholder image first. 
# For now, pointing to the intended image path.

resource "google_cloud_run_v2_service" "default" {
  name     = "psc-demo-service"
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"
  labels   = var.labels

  template {
    service_account = google_service_account.app_sa.email

    containers {
      image = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.repo.name}/app:latest"
      
      env {
        name  = "GOOGLE_CLOUD_PROJECT"
        value = var.project_id
      }
      env {
        name  = "GOOGLE_CLOUD_LOCATION"
        value = var.region
      }
    }

    vpc_access {
      network_interfaces {
        network    = google_compute_network.vpc.name
        subnetwork = google_compute_subnetwork.subnet.name
      }
      egress = "ALL_TRAFFIC" # Force all traffic through VPC to hit the DNS/PSC path
    }
  }
  
  depends_on = [google_artifact_registry_repository.repo]
}

# Allow unauthenticated invocations for testing (BE CAREFUL IN PROD)
# Removed due to Org Policy restrictions on allUsers. Use authenticated invocation.
# resource "google_cloud_run_service_iam_binding" "default" {
#   location = google_cloud_run_v2_service.default.location
#   service  = google_cloud_run_v2_service.default.name
#   role     = "roles/run.invoker"
#   members = [
#     "allUsers"
#   ]
# }

output "service_url" {
  value = google_cloud_run_v2_service.default.uri
}
