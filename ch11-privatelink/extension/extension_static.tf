# extension_static.tf — 정적 콘텐츠 버킷(비공개)과 파일. 버킷 정책은 17절에서 콘솔로 넣는다.

resource "aws_s3_bucket" "site" {
  bucket        = local.site_bucket
  force_destroy = true # 정리 때 콘솔로 올린 config.js까지 함께 지운다
  tags          = { Name = local.site_bucket }
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket                  = aws_s3_bucket.site.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "index" {
  bucket        = aws_s3_bucket.site.id
  key           = "index.html"
  source        = "${path.module}/site/index.html"
  etag          = filemd5("${path.module}/site/index.html")
  content_type  = "text/html; charset=utf-8"
  cache_control = "no-cache"
}

resource "aws_s3_object" "app" {
  bucket        = aws_s3_bucket.site.id
  key           = "app.js"
  source        = "${path.module}/site/app.js"
  etag          = filemd5("${path.module}/site/app.js")
  content_type  = "application/javascript; charset=utf-8"
  cache_control = "no-cache"
}
