#!/bin/bash
# 기본 실습 환경을 만든다(0장 실습 A). 이미 있는 리소스는 건너뛰므로 중간에 실패하면 원인을 고친 뒤 다시 실행한다.
#   VPC 1 · 퍼블릭 서브넷 1 · IGW · 라우팅 테이블 · 보안 그룹 · 키 페어 · EC2 서비스 역할 · 테스트 EC2 · 비공개 실습 버킷 · ssh_config
source "$(dirname "$0")/lab-common.sh"

# 1) VPC·서브넷·IGW·라우팅
VPC=$(vpc_id vpc)
if ! nz "$VPC"; then
  VPC=$(aws ec2 create-vpc --cidr-block "$LAB_VPC_CIDR" --tag-specifications "$(TAGS vpc vpc)" \
    --query Vpc.VpcId --output text)
  aws ec2 wait vpc-available --vpc-ids "$VPC"
  log "VPC 생성: $VPC"
fi
aws ec2 modify-vpc-attribute --vpc-id "$VPC" --enable-dns-hostnames '{"Value":true}'

SUBNET=$(subnet_id public)
if ! nz "$SUBNET"; then
  SUBNET=$(aws ec2 create-subnet --vpc-id "$VPC" --cidr-block "$LAB_SUBNET_CIDR" --availability-zone "$LAB_AZ_A" \
    --tag-specifications "$(TAGS subnet public)" --query Subnet.SubnetId --output text)
  log "서브넷 생성: $SUBNET"
fi

IGW=$(igw_id igw)
if ! nz "$IGW"; then
  IGW=$(aws ec2 create-internet-gateway --tag-specifications "$(TAGS internet-gateway igw)" \
    --query InternetGateway.InternetGatewayId --output text)
  log "IGW 생성: $IGW"
fi
IGW_VPC=$(q aws ec2 describe-internet-gateways --internet-gateway-ids "$IGW" --query 'InternetGateways[0].Attachments[0].VpcId')
nz "$IGW_VPC" || aws ec2 attach-internet-gateway --internet-gateway-id "$IGW" --vpc-id "$VPC"

RT=$(rt_id public-rt)
if ! nz "$RT"; then
  RT=$(aws ec2 create-route-table --vpc-id "$VPC" --tag-specifications "$(TAGS route-table public-rt)" \
    --query RouteTable.RouteTableId --output text)
  log "라우팅 테이블 생성: $RT"
fi
CUR_RT=$(q aws ec2 describe-route-tables --filters "Name=association.subnet-id,Values=$SUBNET" --query 'RouteTables[0].RouteTableId')
[ "$CUR_RT" = "$RT" ] || aws ec2 associate-route-table --route-table-id "$RT" --subnet-id "$SUBNET" >/dev/null
aws ec2 replace-route --route-table-id "$RT" --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW" >/dev/null 2>&1 \
  || aws ec2 create-route --route-table-id "$RT" --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW" >/dev/null

# 2) 보안 그룹(SSH는 관리 터미널의 현재 공인 IP만)
SG=$(sg_id test-sg)
if ! nz "$SG"; then
  SG=$(aws ec2 create-security-group --group-name "$P-test-sg" --description "SecOps lab test instance" \
    --vpc-id "$VPC" --tag-specifications "$(TAGS security-group test-sg)" --query GroupId --output text)
  log "보안 그룹 생성: $SG"
fi
"$(dirname "$0")/myip-sg.sh"

# 3) 키 페어
KEY_NAME="$P-key"; KEY_FILE="$LAB_HOME/$KEY_NAME.pem"
if aws ec2 describe-key-pairs --key-names "$KEY_NAME" >/dev/null 2>&1; then
  [ -f "$KEY_FILE" ] || die "키 페어 $KEY_NAME 은 있는데 $KEY_FILE 이 없다. 콘솔에서 키 페어를 지우고 다시 실행한다"
else
  aws ec2 create-key-pair --key-name "$KEY_NAME" --key-type ed25519 \
    --tag-specifications "$(TAGS key-pair key)" --query KeyMaterial --output text > "$KEY_FILE"
  chmod 400 "$KEY_FILE"; log "키 페어 생성: $KEY_FILE"
fi

# 4) EC2 서비스 역할(권한 정책 없음, 1장 실습 B에서 사용)
ROLE="$P-ec2-role"
if ! role_exists "$ROLE"; then
  aws iam create-role --role-name "$ROLE" --tags Key=Name,Value="$ROLE" Key=Owner,Value="$LAB_OWNER" \
    --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
  log "EC2 서비스 역할 생성: $ROLE"
fi
if ! aws iam get-instance-profile --instance-profile-name "$ROLE" >/dev/null 2>&1; then
  aws iam create-instance-profile --instance-profile-name "$ROLE" \
    --tags Key=Name,Value="$ROLE" Key=Owner,Value="$LAB_OWNER" >/dev/null
fi
N=$(q aws iam get-instance-profile --instance-profile-name "$ROLE" --query 'length(InstanceProfile.Roles)')
if [ "${N:-0}" = 0 ]; then
  aws iam add-role-to-instance-profile --instance-profile-name "$ROLE" --role-name "$ROLE"
  log "인스턴스 프로필 반영 대기(15초)"; sleep 15
fi

# 5) 테스트 EC2(Ubuntu 24.04, t3.small). IMDS는 점검 실습(1장 8.2, 2장 7.2)을 위해 토큰 선택(optional)으로 시작한다.
INST=$(inst_id test)
if ! nz "$INST"; then
  AMI=$(aws ssm get-parameter \
    --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
    --query Parameter.Value --output text)
  cat > "$LAB_HOME/test-userdata.sh" <<'UD'
#!/bin/bash
# 테스트 EC2 안에서 서비스 역할을 확인할 AWS CLI(1장 실습 B)
snap install aws-cli --classic || true
UD
  INST=$(aws ec2 run-instances --image-id "$AMI" --instance-type t3.small --key-name "$KEY_NAME" \
    --subnet-id "$SUBNET" --security-group-ids "$SG" --associate-public-ip-address \
    --iam-instance-profile Name="$ROLE" --metadata-options HttpTokens=optional,HttpEndpoint=enabled \
    --user-data "file://$LAB_HOME/test-userdata.sh" \
    --tag-specifications "$(TAGS instance test)" "$(TAGS volume test)" "$(TAGS network-interface test)" \
    --query 'Instances[0].InstanceId' --output text) \
    || die "EC2 생성 실패. 인스턴스 프로필 반영이 늦었다면 1분 뒤 다시 실행한다"
  log "테스트 EC2 생성: $INST"
fi
STATE_NOW=$(q aws ec2 describe-instances --instance-ids "$INST" --query 'Reservations[0].Instances[0].State.Name')
[ "$STATE_NOW" = stopped ] && aws ec2 start-instances --instance-ids "$INST" >/dev/null
aws ec2 wait instance-running --instance-ids "$INST"

# 6) 비공개 실습 버킷(공개 차단·SSE-S3)
BUCKET=$(bucket_name check)
if ! nz "$BUCKET"; then
  BUCKET="$P-check-$ACCOUNT-$(head -c 4 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  aws s3api create-bucket --bucket "$BUCKET" --object-ownership BucketOwnerEnforced \
    --create-bucket-configuration LocationConstraint="$LAB_REGION" >/dev/null
  log "실습 버킷 생성: $BUCKET"
fi
aws s3api put-public-access-block --bucket "$BUCKET" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-encryption --bucket "$BUCKET" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-bucket-tagging --bucket "$BUCKET" \
  --tagging "TagSet=[{Key=Name,Value=$P-check},{Key=Owner,Value=$LAB_OWNER}]"

"$(dirname "$0")/lab-env-refresh.sh"
log "기본 환경 준비 완료. 다음: source ~/labs/secops/lab-config.sh 후 ssh -F \"\$LAB_SSH_CONFIG\" test hostname"
