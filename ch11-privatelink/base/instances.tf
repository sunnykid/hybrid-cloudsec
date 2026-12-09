# instances.tf — 제공자 관리용 EC2, 웹 서버 2대, 소비자 Client

resource "aws_instance" "provider_admin" {
  ami                         = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type               = "t3.micro"
  key_name                    = aws_key_pair.lab.key_name
  subnet_id                   = aws_subnet.provider_public.id
  vpc_security_group_ids      = [aws_security_group.provider_admin.id]
  associate_public_ip_address = true

  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = "${local.name_prefix}-provider-admin" }
}

resource "aws_instance" "web" {
  for_each = aws_subnet.provider_private

  ami                    = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type          = "t3.micro"
  key_name               = aws_key_pair.lab.key_name
  subnet_id              = each.value.id
  private_ip             = local.web_private_ips[each.key]
  vpc_security_group_ids = [aws_security_group.web.id]

  metadata_options {
    http_tokens = "required"
  }

  # 인터넷 출구가 없으므로 패키지를 설치하지 않고 Ubuntu 기본 python3로 웹 서버를 띄운다.
  user_data = <<-EOF
    #!/bin/bash
    mkdir -p /srv/www
    echo "<h1>$(hostname) - provider web ${each.key}</h1>" > /srv/www/index.html
    cat > /etc/systemd/system/lab-web.service <<'UNIT'
    [Unit]
    Description=Lab web service
    After=network-online.target
    [Service]
    ExecStart=/usr/bin/python3 -m http.server ${var.service_port} --bind 0.0.0.0 --directory /srv/www
    Restart=always
    [Install]
    WantedBy=multi-user.target
    UNIT
    systemctl daemon-reload
    systemctl enable --now lab-web
  EOF

  tags = { Name = "${local.name_prefix}-web-${each.key}" }
}

resource "aws_instance" "client" {
  ami                         = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type               = "t3.micro"
  key_name                    = aws_key_pair.lab.key_name
  subnet_id                   = aws_subnet.consumer_public.id
  vpc_security_group_ids      = [aws_security_group.client.id]
  associate_public_ip_address = true

  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = "${local.name_prefix}-client" }
}
