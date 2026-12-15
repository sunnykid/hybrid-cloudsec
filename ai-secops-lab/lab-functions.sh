lab_wait_value() {
  local expected="$1" attempts="$2" interval="$3" value n
  shift 3
  for ((n=1; n<=attempts; n++)); do
    if ! value=$("$@"); then
      echo "상태 조회 실패: 인증·권한·리전·리소스 ID를 확인한다." >&2
      return 1
    fi
    printf '상태 확인 %s/%s: %s\n' "$n" "$attempts" "${value:-<empty>}" >&2
    [ "$value" = "$expected" ] && return 0
    case "$value" in
      *FAILED*|*failed*|*REJECTED*|*rejected*)
        echo "실패 상태이므로 다음 단계로 진행하지 않는다." >&2; return 1 ;;
    esac
    (( n < attempts )) && sleep "$interval"
  done
  echo "대기 한도 초과: 리소스 상태를 확인한 뒤 해당 단계부터 재개한다." >&2
  return 1
}
lab_save_env() {
  export -p | grep '^declare -x LAB_' | grep -v -E '^declare -x LAB_(PROFILE|REGION|PREFIX|OWNER|AZ_A|VPC_CIDR|SUBNET_CIDR|HOME|WORK|SHARED_TRAIL|CT_LOG_GROUP)=' \
    > "$LAB_HOME/lab-env.sh"
  chmod 600 "$LAB_HOME/lab-env.sh"
}
