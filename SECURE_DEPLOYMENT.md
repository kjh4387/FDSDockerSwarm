# 보안을 고려한 FDS Orchestrator 배포 가이드

## 1. 로컬 개발 환경 (.env 파일 사용)

### 1.1 .env 파일 생성
```bash
cp .env.example .env
nano .env
```

### 1.2 .gitignore에 .env 추가
```bash
echo ".env" >> .gitignore
echo ".env.*" >> .gitignore
echo "!.env.example" >> .gitignore
```

### 1.3 환경별 설정 파일
```bash
.env.development    # 개발 환경
.env.staging       # 스테이징 환경  
.env.production    # 프로덕션 환경
```

## 2. Docker Secrets 사용 (Swarm 모드)

### 2.1 Secret 생성
```bash
# SMB 비밀번호를 secret으로 생성
echo "YourSecurePassword" | docker secret create smb_password -

# 파일에서 secret 생성
docker secret create smb_credentials credentials.txt

# Secret 목록 확인
docker secret ls
```

### 2.2 docker-compose.yml 수정
```yaml
version: '3.8'

secrets:
  smb_password:
    external: true
  smb_credentials:
    external: true

services:
  scheduler:
    image: fds-scheduler:latest
    environment:
      - SMB_SERVER=${SMB_SERVER}
      - SMB_SHARE=${SMB_SHARE}
      - SMB_USER=${SMB_USER}
      - SMB_PASSWORD_FILE=/run/secrets/smb_password
    secrets:
      - smb_password
    # ... 나머지 설정

  worker:
    image: fds-worker:latest
    environment:
      - SMB_PASSWORD_FILE=/run/secrets/smb_password
    secrets:
      - smb_password
    # ... 나머지 설정
```

### 2.3 Python 코드에서 Secret 읽기
```python
# scheduler.py 또는 worker.py 수정
import os

def get_smb_password():
    # Docker secret 파일에서 읽기
    password_file = os.getenv('SMB_PASSWORD_FILE')
    if password_file and os.path.exists(password_file):
        with open(password_file, 'r') as f:
            return f.read().strip()
    # 환경 변수에서 읽기 (fallback)
    return os.getenv('SMB_PASSWORD', '')

# 사용
smb_password = get_smb_password()
```

## 3. GitHub Actions와 Secrets 활용

### 3.1 GitHub Secrets 설정
GitHub 저장소에서:
1. Settings → Secrets and variables → Actions
2. New repository secret 클릭
3. 다음 secrets 추가:
   - `SMB_SERVER`
   - `SMB_USER`
   - `SMB_PASSWORD`
   - `DOCKER_REGISTRY_TOKEN`

### 3.2 GitHub Actions 워크플로우
`.github/workflows/deploy.yml`:
```yaml
name: Deploy FDS Orchestrator

on:
  push:
    branches: [ main ]
  workflow_dispatch:

jobs:
  deploy:
    runs-on: ubuntu-latest
    
    steps:
    - uses: actions/checkout@v3
    
    - name: Create .env file
      run: |
        cat > .env << EOF
        SMB_SERVER=${{ secrets.SMB_SERVER }}
        SMB_SHARE=FDS_Share
        SMB_USER=${{ secrets.SMB_USER }}
        SMB_PASSWORD=${{ secrets.SMB_PASSWORD }}
        SMB_MOUNT_PATH=/mnt/fds_share
        REDIS_PORT=6379
        WORKER_REPLICAS=2
        FDS_EXECUTABLE=fds
        FDS_PATH=/usr/local/bin
        EOF
    
    - name: Deploy to server
      uses: appleboy/ssh-action@v0.1.5
      with:
        host: ${{ secrets.DEPLOY_HOST }}
        username: ${{ secrets.DEPLOY_USER }}
        key: ${{ secrets.DEPLOY_SSH_KEY }}
        script: |
          cd /opt/fds-orchestrator
          git pull
          docker stack deploy -c docker-compose.yml fds-orchestrator
```

## 4. 환경 변수 암호화 (추가 보안)

### 4.1 암호화 스크립트
`scripts/encrypt-env.sh`:
```bash
#!/bin/bash
# 환경 변수 암호화

if [ -z "$ENCRYPTION_KEY" ]; then
    echo "Error: ENCRYPTION_KEY not set"
    exit 1
fi

# .env 파일 암호화
openssl enc -aes-256-cbc -salt -in .env -out .env.enc -k "$ENCRYPTION_KEY"
echo ".env encrypted to .env.enc"
```

### 4.2 복호화 스크립트
`scripts/decrypt-env.sh`:
```bash
#!/bin/bash
# 환경 변수 복호화

if [ -z "$ENCRYPTION_KEY" ]; then
    echo "Error: ENCRYPTION_KEY not set"
    exit 1
fi

# .env.enc 파일 복호화
openssl enc -aes-256-cbc -d -in .env.enc -out .env -k "$ENCRYPTION_KEY"
echo ".env.enc decrypted to .env"
```

### 4.3 배포 시 사용
```bash
# 암호화 키를 환경 변수로 설정
export ENCRYPTION_KEY="your-strong-encryption-key"

# 복호화 후 배포
./scripts/decrypt-env.sh
./scripts/deploy.sh
```

## 5. Kubernetes Secrets (향후 확장 시)

### 5.1 Secret 생성
```yaml
apiVersion: v1
kind: Secret
metadata:
  name: smb-credentials
type: Opaque
data:
  username: <base64-encoded-username>
  password: <base64-encoded-password>
```

### 5.2 Deployment에서 사용
```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: fds-scheduler
spec:
  template:
    spec:
      containers:
      - name: scheduler
        env:
        - name: SMB_USER
          valueFrom:
            secretKeyRef:
              name: smb-credentials
              key: username
        - name: SMB_PASSWORD
          valueFrom:
            secretKeyRef:
              name: smb-credentials
              key: password
```

## 6. 보안 Best Practices

### 6.1 최소 권한 원칙
```powershell
# Windows: FDS 전용 사용자 생성
$Password = ConvertTo-SecureString "ComplexP@ssw0rd!" -AsPlainText -Force
New-LocalUser -Name "FDS_Service" -Password $Password -PasswordNeverExpires

# 필요한 폴더에만 권한 부여
$acl = Get-Acl "C:\FDS_Share"
$permission = "FDS_Service","Modify","ContainerInherit,ObjectInherit","None","Allow"
$accessRule = New-Object System.Security.AccessControl.FileSystemAccessRule $permission
$acl.SetAccessRule($accessRule)
Set-Acl "C:\FDS_Share" $acl
```

### 6.2 감사 로깅
```yaml
# docker-compose.yml에 추가
services:
  scheduler:
    logging:
      driver: "json-file"
      options:
        max-size: "10m"
        max-file: "3"
    environment:
      - AUDIT_LOG_ENABLED=true
```

### 6.3 네트워크 격리
```yaml
networks:
  fds_network:
    driver: overlay
    encrypted: true
    attachable: false
    internal: false
```

## 7. 로컬 개발 vs 프로덕션 배포

### 개발 환경
```bash
# .env.development
SMB_SERVER=192.168.1.100
SMB_USER=dev_user
SMB_PASSWORD=dev_password
```

### 프로덕션 환경
```bash
# GitHub Actions 또는 CI/CD에서 자동 생성
# Secrets에서 가져온 값으로 .env 생성
```

## 추천 구성

1. **개발**: `.env` 파일 사용 (gitignore)
2. **스테이징/프로덕션**: Docker Secrets 또는 GitHub Secrets
3. **CI/CD**: GitHub Actions + Secrets
4. **모니터링**: 접근 로그 및 감사 추적

이 방식으로 내부망에서도 적절한 보안을 유지하면서 편리하게 배포할 수 있습니다.