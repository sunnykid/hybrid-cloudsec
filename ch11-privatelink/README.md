# 11장 PrivateLink 실습 코드 (교안 v0.7)

- base/        : 7~8절 기본 환경(리소스 36개). 작업 디렉터리에 이 폴더의 .tf 파일을 복사해 시작한다.
- privatelink/ : 11절 PrivateLink 구성(리소스 10개). 10절에서 콘솔 구성을 지운 뒤 같은 작업 디렉터리에 복사한다.
- extension/   : 16절 확장 실습(리소스 30개). extension_*.tf와 site/ 폴더를 같은 작업 디렉터리에 복사한다.
                 terraform.tfvars에 public_zone_name 을 추가한다(16.1절).

terraform.tfvars, backend.hcl은 교안 7.7절 명령으로 만든다.
site/config.js는 18.5절에서 Cognito 값을 넣어 직접 만든다.
