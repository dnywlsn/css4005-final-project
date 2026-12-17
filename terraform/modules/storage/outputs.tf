output "bucket_name" {
  value = data.aws_s3_bucket.files.bucket
}

output "bucket_arn" {
  value = data.aws_s3_bucket.files.arn
}

output "ecr_arn" {
  value = aws_ecr_repository.app.arn
}

output "ecr_url" {
  value = aws_ecr_repository.app.repository_url
}

# registry host name (before the first slash)
output "ecr_registry" {
  value = split("/", aws_ecr_repository.app.repository_url)[0]
}
