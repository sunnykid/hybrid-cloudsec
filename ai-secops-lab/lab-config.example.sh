# lab-config.example.sh — 복사해 lab-config.sh로 만들고 접두어를 바꾼다.
# ~/labs/secops/lab-config.sh — 새 터미널을 열 때마다 source 한다
export LAB_PROFILE="lab"
export LAB_REGION="ap-northeast-2"
export LAB_PREFIX="kys-secops"            # <이니셜>-secops 로 바꾼다
export LAB_OWNER="${LAB_PREFIX%%-*}"      # Owner 태그 값(이니셜)
export LAB_AZ_A="ap-northeast-2a"
export LAB_VPC_CIDR="10.80.0.0/16"        # 다른 실습망과 겹치면 바꾼다
export LAB_SUBNET_CIDR="10.80.0.0/24"
export LAB_HOME="$HOME/labs/secops"
export LAB_WORK="$LAB_HOME"               # 장별 작업 디렉터리(ch01 등)와 Python 가상환경(.venv)도 같은 폴더에 둔다
# 계정 공용 리소스(강사가 만든다. 이름을 바꾸지 않는다)
export LAB_SHARED_TRAIL="secops-trail"                 # 2장 공용 Trail
export LAB_CT_LOG_GROUP="aws-cloudtrail-logs-secops"   # 6장 공용 Trail의 CloudWatch Logs 전달 대상

# AWS CLI·SDK 공통 환경
export AWS_PROFILE="$LAB_PROFILE" AWS_REGION="$LAB_REGION" AWS_DEFAULT_REGION="$LAB_REGION"
export REGION="$LAB_REGION" AWS_PAGER=""
umask 077
case ":$PATH:" in *":$LAB_HOME/bin:"*) ;; *) export PATH="$LAB_HOME/bin:$PATH" ;; esac
[ -f "$LAB_HOME/lab-functions.sh" ] && source "$LAB_HOME/lab-functions.sh"
[ -f "$LAB_HOME/lab-env.sh" ] && source "$LAB_HOME/lab-env.sh"
[ -f "$LAB_WORK/.venv/bin/activate" ] && [ -z "${VIRTUAL_ENV:-}" ] && source "$LAB_WORK/.venv/bin/activate"

# 교안 본문이 쓰는 짧은 이름(값이 있을 때만)
lab_alias() { [ -n "${2:-}" ] && export "$1=$2"; return 0; }
lab_alias ACCOUNT_ID          "${LAB_ACCOUNT_ID:-}"
lab_alias INSTANCE_ID         "${LAB_INSTANCE_ID:-}"
lab_alias ALLOWED_INSTANCE_ID "${LAB_INSTANCE_ID:-}"
lab_alias VPC_ID              "${LAB_VPC_ID:-}"
lab_alias BUCKET              "${LAB_BUCKET:-}"
lab_alias KEY_FILE            "${LAB_KEY_FILE:-}"
lab_alias TEST_PUBLIC_IP      "${LAB_TEST_PUBLIC_IP:-}"
lab_alias DETECTOR_ID         "${LAB_DETECTOR_ID:-}"
lab_alias TRAIL_NAME          "${LAB_TRAIL_NAME:-}"
lab_alias CT_LOG_GROUP        "${LAB_CT_LOG_GROUP:-}"
lab_alias QUARANTINE_SG_ID    "${LAB_QUARANTINE_SG_ID:-}"
lab_alias TOPIC_ARN           "${LAB_TOPIC_ARN:-}"
lab_alias SFN_ARN             "${LAB_SFN_ARN:-}"
lab_alias TABLE_NAME          "${LAB_TABLE_NAME:-}"
true
