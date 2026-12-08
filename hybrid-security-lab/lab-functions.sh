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
      deleted|deleting|DELETED|DELETING|ACTION_NEEDED|failing|rejecting)
        echo "리소스가 삭제(중)이거나 조치가 필요한 상태($value)다. 변수에 든 ID가 오래된 것인지 확인한다: lab-env-refresh.sh 후 source lab-config.sh" >&2
        return 1 ;;
    esac
    (( n < attempts )) && sleep "$interval"
  done
  echo "대기 한도 초과: 리소스 상태를 확인한 뒤 해당 단계부터 재개한다." >&2
  return 1
}
# lab_save_env: 현재 셸의 LAB_ 변수(리소스 ID 등)를 $LAB_HOME/lab-env.sh에 저장한다.
#   - 설정 변수(lab-config.sh에서 정하는 값)는 저장하지 않는다. 설정 파일을 고치면 그 값이 항상 우선한다.
#   - 파일 맨 앞에 "이전 리소스 ID 지우기" 줄을 넣는다. 불러올 때 셸에 남아 있던 옛 ID(삭제된 TGW 등)를 먼저 지운다.
#   - 임시 파일에 쓴 뒤 교체하므로 저장 도중 실패해도 기존 파일이 비지 않는다.
_LAB_CONFIG_RE='^(LAB_PROFILE|LAB_REGION|LAB_PREFIX|LAB_OWNER|LAB_DOMAIN|LAB_AZ_A|LAB_AZ_C|LAB_HOME)$'
lab_save_env() {
  local tmp
  : "${LAB_HOME:?먼저 source ~/labs/hybrid/lab-config.sh 를 실행한다}"
  tmp=$(mktemp "$LAB_HOME/.lab-env.XXXXXX") || { echo "lab-env.sh 임시 파일 생성 실패" >&2; return 1; }
  if {
    echo '# lab-env.sh — lab_save_env가 만든 리소스 ID 파일. 직접 고치지 않는다.'
    echo "for _v in \$(compgen -v LAB_); do [[ \$_v =~ $_LAB_CONFIG_RE ]] || unset \"\$_v\"; done; unset _v"
    export -p | grep '^declare -x LAB_' | grep -Ev '^declare -x (LAB_PROFILE|LAB_REGION|LAB_PREFIX|LAB_OWNER|LAB_DOMAIN|LAB_AZ_A|LAB_AZ_C|LAB_HOME)=' || true
  } > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$LAB_HOME/lab-env.sh"; then
    return 0
  fi
  rm -f "$tmp"; echo "lab-env.sh 저장 실패. 기존 파일을 보존한다" >&2; return 1
}
