# lab-config.example.sh — 복사해 lab-config.sh로 만들고 접두어·도메인을 바꾼다.
# ~/labs/hybrid/lab-config.sh — 새 터미널을 열 때마다 source 한다
export LAB_PROFILE="lab"
export LAB_REGION="ap-northeast-2"
export LAB_PREFIX="kys-hybrid"            # <이니셜>-hybrid 로 바꾼다
export LAB_OWNER="${LAB_PREFIX%%-*}"      # Owner 태그 값(이니셜)
export LAB_DOMAIN="kys.example.com"        # 본인 하위 도메인(<이니셜>.<강사 도메인>), 7·8장에서 사용
export LAB_AZ_A="ap-northeast-2a"
export LAB_AZ_C="ap-northeast-2c"
export LAB_HOME="$HOME/labs/hybrid"
export AWS_PROFILE="$LAB_PROFILE" AWS_REGION="$LAB_REGION"
case ":$PATH:" in *":$LAB_HOME/bin:"*) ;; *) export PATH="$LAB_HOME/bin:$PATH" ;; esac
[ -f "$LAB_HOME/lab-functions.sh" ] && source "$LAB_HOME/lab-functions.sh"
[ -f "$LAB_HOME/lab-env.sh" ] && source "$LAB_HOME/lab-env.sh"
true
