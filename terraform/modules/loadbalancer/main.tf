# Global external HTTPS load balancer in front of the k3s nodes (Traefik on port 80 of every node).
# Backends are in 2 zones (one instance group per zone), health check GET /readyz.

locals {
  zones = distinct([for n in var.nodes : n.zone])
}

resource "google_compute_global_address" "lb" {
  name = "${var.prefix}-lb-ip"
}

resource "google_compute_health_check" "app" {
  name                = "${var.prefix}-hc"
  check_interval_sec  = 15
  timeout_sec         = 5
  healthy_threshold   = 2
  unhealthy_threshold = 2

  http_health_check {
    port         = 80
    request_path = "/readyz"
  }

  log_config {
    enable = true
  }
}

# one unmanaged instance group per zone, the nodes are put into the group of their zone
resource "google_compute_instance_group" "zone" {
  for_each  = toset(local.zones)
  name      = "${var.prefix}-ig-${each.value}"
  zone      = each.value
  instances = [for n in var.nodes : n.self_link if n.zone == each.value]

  named_port {
    name = "http"
    port = 80
  }
}

resource "google_compute_backend_service" "app" {
  name                  = "${var.prefix}-backend"
  protocol              = "HTTP"
  port_name             = "http"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  timeout_sec           = 30
  health_checks         = [google_compute_health_check.app.id]

  dynamic "backend" {
    for_each = google_compute_instance_group.zone
    content {
      group           = backend.value.id
      balancing_mode  = "UTILIZATION"
      max_utilization = 0.8
      capacity_scaler = 1.0
    }
  }

  log_config {
    enable      = true
    sample_rate = 1.0
  }
}

resource "google_compute_url_map" "https" {
  name            = "${var.prefix}-urlmap"
  default_service = google_compute_backend_service.app.id
}

# ---------- HTTPS with a self-signed certificate (no domain name, see ADR-004) ----------
resource "tls_private_key" "lb" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "lb" {
  private_key_pem       = tls_private_key.lb.private_key_pem
  validity_period_hours = 8760
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]

  subject {
    common_name  = "${var.prefix}.example.com"
    organization = "CSS4005 student project"
  }
}

resource "google_compute_ssl_certificate" "lb" {
  name_prefix = "${var.prefix}-cert-"
  private_key = tls_private_key.lb.private_key_pem
  certificate = tls_self_signed_cert.lb.cert_pem

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_compute_ssl_policy" "modern" {
  name            = "${var.prefix}-ssl-policy"
  profile         = "MODERN"
  min_tls_version = "TLS_1_2" # TLS 1.2 and 1.3
}

resource "google_compute_target_https_proxy" "https" {
  name             = "${var.prefix}-https-proxy"
  url_map          = google_compute_url_map.https.id
  ssl_certificates = [google_compute_ssl_certificate.lb.id]
  ssl_policy       = google_compute_ssl_policy.modern.id
}

resource "google_compute_global_forwarding_rule" "https" {
  name                  = "${var.prefix}-https"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  target                = google_compute_target_https_proxy.https.id
  ip_address            = google_compute_global_address.lb.address
  port_range            = "443"
}

# ---------- port 80 only redirects to HTTPS ----------
resource "google_compute_url_map" "redirect" {
  name = "${var.prefix}-redirect"

  default_url_redirect {
    https_redirect         = true
    redirect_response_code = "MOVED_PERMANENTLY_DEFAULT"
    strip_query            = false
  }
}

resource "google_compute_target_http_proxy" "redirect" {
  name    = "${var.prefix}-http-proxy"
  url_map = google_compute_url_map.redirect.id
}

resource "google_compute_global_forwarding_rule" "http" {
  name                  = "${var.prefix}-http"
  load_balancing_scheme = "EXTERNAL_MANAGED"
  target                = google_compute_target_http_proxy.redirect.id
  ip_address            = google_compute_global_address.lb.address
  port_range            = "80"
}
