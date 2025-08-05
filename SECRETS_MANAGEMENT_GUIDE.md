# FDS Orchestrator - Secrets Management Guide

## Overview

보안 자격 증명(SMB 비밀번호 등)을 안전하게 관리하는 방법을 제공합니다.

## 1. Secrets 관리 방법 비교

### 방법 1: 환경 변수 (.env 파일)
**장점:**
- 구현이 간단
- 개발/테스트에 적합
- 빠른 설정 가능

**단점:**
- 파일에 평문으로 저장
- 실수로 커밋될 위험

**사용 시기:**
- 개발 환경
- POC (Proof of Concept)
- 빠른 테스트

### 방법 2: Docker Secrets
**장점:**
- Docker Swarm 내장 기능
- 암호화되어 저장
- 컨테이너에만 노출
- 런타임에만 메모리에 존재

**단점:**
- Swarm 모드 필요
- 초기 설정 복잡

**사용 시기:**
- 프로덕션 환경
- 보안이 중요한 환경

### 방법 3: HashiCorp Vault
**장점:**
- 엔터프라이즈급 보안
- 자격 증명 자동 로테이션
- 감사 로깅
- 세밀한 접근 제어

**단점:**
- 별도 인프라 필요
- 복잡한 설정

**사용 시기:**
- 대규모 엔터프라이즈
- 규정 준수 필요

## 2. Docker Secrets 구현 방법

### 2.1 수동 설정

```bash
# Secret 생성
echo -n "YourSMBPassword" | docker secret create smb_password -

# Secret 확인
docker secret ls

# Secret 검사 (내용은 볼 수 없음)
docker secret inspect smb_password
```

### 2.2 docker-compose.yml 수정

```yaml
version: '3.8'

secrets:
  smb_password:
    external: true

services:
  scheduler:
    image: fds-scheduler:latest
    secrets:
      - smb_password
    environment:
      - SMB_USER=${SMB_USER}
      - SMB_PASSWORD_FILE=/run/secrets/smb_password
```

### 2.3 애플리케이션 코드 수정

```python
def get_smb_password():
    # Docker secret에서 읽기
    password_file = os.getenv('SMB_PASSWORD_FILE')
    if password_file and os.path.exists(password_file):
        with open(password_file, 'r') as f:
            return f.read().strip()
    # Fallback to environment variable
    return os.getenv('SMB_PASSWORD', '')
```

## 3. 자동화된 Secrets 설정

### 3.1 Windows 호스트에서
```powershell
# setup-windows-host.ps1 실행
.\setup-windows-host.ps1

# 자동으로 생성되는 파일:
# - windows-host-config.json (설정 정보)
# - generated.env (환경 변수)
```

### 3.2 Ubuntu Orchestrator에서
```bash
# 전체 자동 설정 (Docker Secrets 포함)
./setup-ubuntu-orchestrator.sh

# 메뉴에서 선택:
# 2) Docker secrets (recommended)
```

### 3.3 자동 Secret 로테이션
```bash
# 생성된 스크립트 사용
cd /opt/fds-orchestrator/scripts
./rotate-secrets.sh
```

## 4. GitHub Secrets와 CI/CD 통합

### 4.1 GitHub Secrets 설정
1. GitHub 저장소 → Settings → Secrets
2. 다음 secrets 추가:
   - `SMB_SERVER`
   - `SMB_USER`  
   - `SMB_PASSWORD`
   - `DEPLOY_HOST`
   - `DEPLOY_SSH_KEY`

### 4.2 자동 배포 워크플로우
`.github/workflows/deploy.yml`:

```yaml
name: Deploy FDS Orchestrator

on:
  push:
    branches: [ main ]

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
    - uses: actions/checkout@v3
    
    - name: Deploy to server
      uses: appleboy/ssh-action@v0.1.5
      with:
        host: ${{ secrets.DEPLOY_HOST }}
        username: ubuntu
        key: ${{ secrets.DEPLOY_SSH_KEY }}
        script: |
          # Create Docker secret from GitHub secret
          echo "${{ secrets.SMB_PASSWORD }}" | docker secret create smb_password_new -
          
          # Update services
          docker service update \
            --secret-rm smb_password \
            --secret-add smb_password_new \
            fds-orchestrator_scheduler
          
          # Clean up
          docker secret rm smb_password
          docker secret mv smb_password_new smb_password
```

## 5. 보안 Best Practices

### 5.1 개발 환경
```bash
# .gitignore에 추가
.env
.env.*
!.env.example
*.key
*.pem
credentials/
secrets/
```

### 5.2 비밀번호 정책
```python
# 강력한 비밀번호 생성
import secrets
import string

def generate_password(length=16):
    alphabet = string.ascii_letters + string.digits + string.punctuation
    password = ''.join(secrets.choice(alphabet) for i in range(length))
    return password
```

### 5.3 감사 로깅
```python
# 모든 인증 시도 로깅
def log_auth_attempt(username, success):
    logger.info(f"SMB auth attempt - User: {username}, Success: {success}")
```

## 6. Secrets 평가 및 권장사항

### 소규모 팀 / POC
- **권장**: 환경 변수 (.env)
- **이유**: 빠른 설정, 간단한 관리
- **보안**: .gitignore 필수, 팀 내 공유 주의

### 중규모 팀 / 프로덕션
- **권장**: Docker Secrets
- **이유**: 적절한 보안, Docker Swarm 통합
- **보안**: 자동 로테이션 스크립트 활용

### 대규모 / 엔터프라이즈
- **권장**: HashiCorp Vault 또는 클라우드 KMS
- **이유**: 중앙 관리, 규정 준수, 감사
- **보안**: 전문 보안팀 관리 필요

## 7. 문제 해결

### Secret 접근 오류
```bash
# Secret 권한 확인
docker secret inspect smb_password

# 서비스가 secret에 접근 가능한지 확인
docker service inspect fds-orchestrator_scheduler
```

### Secret 업데이트
```bash
# 새 secret 생성
echo -n "NewPassword" | docker secret create smb_password_new -

# 서비스 업데이트
docker service update --secret-rm smb_password --secret-add smb_password_new fds-orchestrator_worker

# 기존 secret 삭제
docker secret rm smb_password
```

## 결론

1. **시작은 간단하게**: .env 파일로 시작
2. **프로덕션 전환 시**: Docker Secrets로 마이그레이션
3. **자동화 활용**: 제공된 스크립트로 설정 자동화
4. **정기 로테이션**: 비밀번호 주기적 변경
5. **모니터링**: 접근 로그 확인