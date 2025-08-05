# FDS Orchestrator 단계별 구성 및 테스트 가이드

## 전체 구성 순서
1. Windows 메인 컴퓨터 설정 및 테스트
2. Ubuntu Orchestrator 서버 설정 및 테스트
3. Docker Swarm 초기화 및 서비스 배포
4. Worker 노드 추가
5. 전체 시스템 통합 테스트

---

## Step 1: Windows 메인 컴퓨터 설정

### 1.1 폴더 생성
```powershell
# PowerShell (관리자 권한)
New-Item -ItemType Directory -Path "C:\FDS_Share" -Force
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Input" -Force
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Calculating" -Force
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Result" -Force
```

### 1.2 SMB 공유 설정
```powershell
# 전용 사용자 생성
$Password = ConvertTo-SecureString "FDSPassword123!" -AsPlainText -Force
New-LocalUser -Name "FDS_User" -Password $Password -Description "FDS Share User"

# SMB 공유 생성
New-SmbShare -Name "FDS_Share" -Path "C:\FDS_Share" -FullAccess "FDS_User"

# 방화벽 규칙 추가 (필요한 경우)
New-NetFirewallRule -DisplayName "SMB-In" -Direction Inbound -Protocol TCP -LocalPort 445 -Action Allow
```

### 1.3 테스트
```powershell
# 공유 확인
Get-SmbShare | Where-Object Name -eq "FDS_Share"

# 테스트 파일 생성
"Test" | Out-File C:\FDS_Share\test.txt

# 로컬에서 공유 접근 테스트
net use \\localhost\FDS_Share /user:FDS_User FDSPassword123!
dir \\localhost\FDS_Share
```

**✅ 체크포인트**: 공유 폴더가 생성되고 접근 가능해야 함

---

## Step 2: Ubuntu Orchestrator 서버 설정

### 2.1 기본 패키지 설치
```bash
# Docker 설치
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh
sudo usermod -aG docker $USER
# 로그아웃 후 다시 로그인

# SMB 클라이언트 설치
sudo apt update
sudo apt install -y cifs-utils
```

### 2.2 SMB 마운트 테스트
```bash
# 임시 마운트로 테스트
sudo mkdir -p /mnt/fds_test
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_test \
  -o username=FDS_User,password=FDSPassword123!,vers=3.0

# 접근 테스트
ls -la /mnt/fds_test
echo "Ubuntu test" | sudo tee /mnt/fds_test/ubuntu_test.txt

# 언마운트
sudo umount /mnt/fds_test
```

### 2.3 영구 마운트 설정
```bash
# 자격 증명 파일 생성
sudo nano /etc/samba/credentials
```

파일 내용:
```
username=FDS_User
password=FDSPassword123!
domain=WORKGROUP
```

```bash
# 권한 설정
sudo chmod 600 /etc/samba/credentials

# fstab 편집
sudo nano /etc/fstab
```

추가할 내용:
```
//WINDOWS_IP/FDS_Share /mnt/fds_share cifs credentials=/etc/samba/credentials,uid=1000,gid=1000,iocharset=utf8,_netdev 0 0
```

```bash
# 마운트
sudo mkdir -p /mnt/fds_share
sudo mount -a

# 확인
df -h | grep fds_share
```

**✅ 체크포인트**: SMB 공유가 마운트되고 읽기/쓰기 가능해야 함

---

## Step 3: Docker Swarm 초기화 및 서비스 배포

### 3.1 프로젝트 파일 복사
```bash
# 프로젝트 디렉토리로 이동 (또는 git clone)
cd /opt
sudo mkdir fds-orchestrator
sudo chown $USER:$USER fds-orchestrator
cd fds-orchestrator

# 파일들을 복사 (scp, git, 또는 수동)
# 필요한 파일 구조:
# - docker-compose.yml
# - .env.example
# - services/
#   - scheduler/
#   - worker/
#   - monitor/
# - scripts/
#   - deploy.sh
```

### 3.2 환경 설정
```bash
# 환경 파일 생성
cp .env.example .env
nano .env
```

수정할 내용:
```bash
SMB_SERVER=WINDOWS_IP      # Windows 메인 컴퓨터 IP
SMB_SHARE=FDS_Share
SMB_USER=FDS_User
SMB_PASSWORD=FDSPassword123!
SMB_MOUNT_PATH=/mnt/fds_share
```

### 3.3 Docker Swarm 초기화
```bash
# Swarm 초기화
docker swarm init

# 토큰 확인 (Worker 추가시 필요)
docker swarm join-token worker
```

### 3.4 서비스 배포
```bash
# 배포 스크립트 실행
chmod +x scripts/deploy.sh
./scripts/deploy.sh
```

### 3.5 서비스 확인
```bash
# 서비스 상태 확인
docker service ls

# 각 서비스 상세 확인
docker service ps fds-orchestrator_redis
docker service ps fds-orchestrator_scheduler
docker service ps fds-orchestrator_monitor

# 로그 확인
docker service logs fds-orchestrator_scheduler
docker service logs fds-orchestrator_monitor
```

### 3.6 웹 대시보드 테스트
```bash
# 브라우저에서 접속
curl http://localhost:8080
```

**✅ 체크포인트**: 
- Redis, Scheduler, Monitor 서비스가 실행 중이어야 함
- 웹 대시보드가 접속 가능해야 함
- Scheduler가 Input 폴더를 모니터링 중이어야 함

---

## Step 4: Worker 노드 추가 (선택적)

### 4.1 Linux Worker 추가
```bash
# FDS 설치
wget https://github.com/firemodels/fds/releases/download/FDS6.7.9/FDS6.7.9_SMV6.7.21_lnx.sh
chmod +x FDS6.7.9_SMV6.7.21_lnx.sh
sudo ./FDS6.7.9_SMV6.7.21_lnx.sh

# SMB 마운트
sudo mkdir -p /mnt/fds_share
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o username=FDS_User,password=FDSPassword123!

# Docker Swarm 참가
docker swarm join --token SWMTKN-1-xxxxx ORCHESTRATOR_IP:2377
```

### 4.2 Worker 서비스 배포 확인
```bash
# Orchestrator에서 실행
docker service ls
docker service ps fds-orchestrator_worker
```

**✅ 체크포인트**: Worker 서비스가 실행 중이어야 함

---

## Step 5: 전체 시스템 통합 테스트

### 5.1 테스트 FDS 파일 준비
Windows 메인 컴퓨터에서:
1. Pyrosim을 열고 간단한 테스트 프로젝트 생성
2. File → Export → FDS 선택
3. `C:\FDS_Share\FDS_Input\test_project\` 폴더에 저장

또는 수동으로 테스트 파일 생성:
```powershell
# 테스트 프로젝트 폴더 생성
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Input\test_project" -Force

# 간단한 FDS 파일 생성
@"
&HEAD CHID='test_case', TITLE='Simple Test Case' /
&TIME T_END=10.0 /
&MESH IJK=10,10,10, XB=0.0,1.0,0.0,1.0,0.0,1.0 /
&TAIL /
"@ | Out-File -FilePath "C:\FDS_Share\FDS_Input\test_project\test_case.fds" -Encoding ASCII
```

### 5.2 처리 과정 모니터링
Ubuntu Orchestrator에서:
```bash
# Scheduler 로그 모니터링
docker service logs -f fds-orchestrator_scheduler

# 폴더 상태 확인
ls -la /mnt/fds_share/FDS_Input/
ls -la /mnt/fds_share/FDS_Calculating/
ls -la /mnt/fds_share/FDS_Result/

# Redis 큐 상태 확인
docker exec $(docker ps -q -f name=redis) redis-cli LLEN fds_job_queue

# Worker 로그 확인
docker service logs -f fds-orchestrator_worker
```

### 5.3 웹 대시보드 확인
브라우저에서 `http://ORCHESTRATOR_IP:8080` 접속하여:
- Job이 큐에 추가되는지 확인
- Worker가 job을 처리하는지 확인
- 완료 상태 확인

### 5.4 결과 확인
Windows 메인 컴퓨터에서:
```powershell
# 결과 폴더 확인
Get-ChildItem C:\FDS_Share\FDS_Result\
```

**✅ 최종 체크포인트**:
1. Input 폴더의 프로젝트가 자동으로 감지됨
2. Calculating 폴더로 이동됨
3. Worker가 FDS 실행
4. 완료 후 Result 폴더로 이동
5. 웹 대시보드에서 전체 과정 확인 가능

---

## 문제 해결

### 문제: Scheduler가 파일을 감지하지 못함
```bash
# Input 폴더 권한 확인
ls -la /mnt/fds_share/FDS_Input/

# Scheduler 로그 확인
docker service logs fds-orchestrator_scheduler --tail 50
```

### 문제: Worker가 FDS를 실행하지 못함
```bash
# Worker 로그 확인
docker service logs fds-orchestrator_worker --tail 100

# FDS 경로 확인 (.env 파일)
cat .env | grep FDS
```

### 문제: SMB 마운트 실패
```bash
# 수동 마운트 테스트
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/test -o username=FDS_User,vers=3.0 -v

# 네트워크 연결 확인
ping WINDOWS_IP
telnet WINDOWS_IP 445
```

---

## 성공 지표

✅ Windows에서 생성한 FDS 프로젝트가 자동으로 처리됨
✅ 웹 대시보드에서 실시간 상태 확인 가능
✅ 처리 완료된 결과가 Windows에서 확인 가능
✅ 여러 프로젝트를 동시에 처리 가능