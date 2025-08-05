# FDS Orchestrator 시스템 구성 테스트 프로시저

## 테스트 환경 요구사항

### 필수 요구사항
- [ ] Windows PC (Pyrosim 설치됨)
- [ ] Ubuntu Server (Docker 설치 가능)
- [ ] 동일 네트워크상의 두 시스템
- [ ] 관리자/sudo 권한

### 네트워크 정보 기록
```
Windows PC IP: _______________
Ubuntu Server IP: _______________
Network Subnet: _______________
```

---

## Phase 1: Windows 호스트 PC 설정 ✅

### 1.1 사전 확인
```powershell
# 관리자 PowerShell에서 실행
# 현재 사용자 확인
whoami
$env:USERNAME

# IP 주소 확인
ipconfig | findstr /i "IPv4"

# 방화벽 상태 확인
Get-NetFirewallProfile | Select Name, Enabled
```

**체크포인트:**
- [ ] 관리자 권한 확인
- [ ] IP 주소 기록
- [ ] 사용자명 기록

### 1.2 자동 설정 스크립트 실행
```powershell
# 스크립트가 있는 디렉토리로 이동
cd C:\Users\USER\repositories\FDSDockerSwarm\setup-scripts

# 스크립트 실행 (옵션 1: 전용 계정 생성)
.\setup-windows-host.ps1

# 또는 (옵션 2: 현재 사용자 사용)
.\setup-windows-host.ps1 -UseCurrentUser
```

**대화형 프롬프트 응답:**
1. 폴더 선택 다이얼로그: FDS 공유할 폴더 선택
2. 생성된 자격 증명 정보 기록

**체크포인트:**
- [ ] 스크립트 정상 실행
- [ ] SMB 공유 생성 확인
- [ ] generated.env 파일 생성 확인
- [ ] 자격 증명 정보 안전하게 보관

### 1.3 수동 검증
```powershell
# SMB 공유 확인
Get-SmbShare | Where-Object Name -eq "FDS_Share"

# 로컬 테스트
net use \\localhost\FDS_Share
dir \\localhost\FDS_Share

# 하위 폴더 확인
Get-ChildItem \\localhost\FDS_Share
```

**체크포인트:**
- [ ] FDS_Share 공유 확인
- [ ] FDS_Input, FDS_Calculating, FDS_Result 폴더 존재
- [ ] 읽기/쓰기 권한 확인

---

## Phase 2: Ubuntu Orchestrator 서버 설정 ✅

### 2.1 서버 접속 및 기본 확인
```bash
# SSH로 Ubuntu 서버 접속
ssh ubuntu@UBUNTU_IP

# 시스템 정보 확인
uname -a
lsb_release -a

# 네트워크 연결 테스트
ping -c 4 WINDOWS_IP
```

**체크포인트:**
- [ ] Ubuntu 서버 접속 성공
- [ ] Windows PC와 네트워크 연결 확인

### 2.2 프로젝트 파일 전송
```bash
# 로컬에서 (별도 터미널)
scp -r C:\Users\USER\repositories\FDSDockerSwarm\fds-orchestrator ubuntu@UBUNTU_IP:~/
scp C:\Users\USER\repositories\FDSDockerSwarm\setup-scripts\*.sh ubuntu@UBUNTU_IP:~/
scp C:\Users\USER\repositories\FDSDockerSwarm\setup-scripts\generated.env ubuntu@UBUNTU_IP:~/
```

**체크포인트:**
- [ ] 프로젝트 파일 전송 완료
- [ ] generated.env 파일 전송 완료

### 2.3 자동 설정 스크립트 실행
```bash
# 스크립트 실행 권한 부여
chmod +x setup-ubuntu-orchestrator.sh

# 스크립트 실행
./setup-ubuntu-orchestrator.sh
```

**메뉴 선택:**
1. `1) Full setup` 선택
2. generated.env 파일 경로 입력
3. Secrets 방법: `1) Environment variables` (테스트용)

**체크포인트:**
- [ ] Docker 설치 완료
- [ ] SMB 마운트 테스트 성공
- [ ] 프로젝트 파일 복사 완료

---

## Phase 3: SMB 연결 테스트 ✅

### 3.1 수동 마운트 테스트
```bash
# 임시 마운트 테스트
sudo mkdir -p /mnt/test_mount
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/test_mount \
  -o username=USERNAME,password=PASSWORD,vers=3.0

# 파일 시스템 확인
ls -la /mnt/test_mount/
df -h | grep test_mount

# 쓰기 테스트
echo "Ubuntu test $(date)" | sudo tee /mnt/test_mount/test_ubuntu.txt

# 언마운트
sudo umount /mnt/test_mount
```

**체크포인트:**
- [ ] 마운트 성공
- [ ] 하위 폴더 보임
- [ ] 파일 쓰기 성공

### 3.2 영구 마운트 설정
```bash
# fstab 확인
cat /etc/fstab | grep fds_share

# 마운트
sudo mount -a

# 확인
mount | grep fds_share
ls -la /mnt/fds_share/
```

**체크포인트:**
- [ ] 영구 마운트 설정 확인
- [ ] 재부팅 후에도 마운트 유지 (선택사항)

---

## Phase 4: Docker Swarm 초기화 및 배포 ✅

### 4.1 Swarm 상태 확인
```bash
# Swarm 모드 확인
docker info | grep Swarm

# 노드 확인
docker node ls
```

**체크포인트:**
- [ ] Swarm: active 상태
- [ ] Manager 노드 확인

### 4.2 서비스 배포
```bash
# 프로젝트 디렉토리로 이동
cd /opt/fds-orchestrator

# 환경 변수 확인
cat .env

# 이미지 빌드 (필요시)
docker build -t fds-scheduler:latest ./services/scheduler/
docker build -t fds-worker:latest ./services/worker/
docker build -t fds-monitor:latest ./services/monitor/

# 스택 배포
docker stack deploy -c docker-compose.yml fds-orchestrator
```

**체크포인트:**
- [ ] 이미지 빌드 성공
- [ ] 스택 배포 완료

### 4.3 서비스 상태 확인
```bash
# 서비스 목록
docker service ls

# 각 서비스 상태
docker service ps fds-orchestrator_redis
docker service ps fds-orchestrator_scheduler
docker service ps fds-orchestrator_monitor
docker service ps fds-orchestrator_worker

# 실행 중인 컨테이너
docker ps
```

**체크포인트:**
- [ ] 모든 서비스 Running 상태
- [ ] Replicas 정상 (1/1 또는 2/2)

---

## Phase 5: 웹 대시보드 확인 ✅

### 5.1 대시보드 접속
```bash
# 로컬에서 curl 테스트
curl http://localhost:8080

# 포트 확인
sudo netstat -tlnp | grep 8080
```

**브라우저 접속:**
- URL: `http://UBUNTU_IP:8080`

**체크포인트:**
- [ ] 웹 페이지 로드 성공
- [ ] Scheduler 상태: Active
- [ ] Worker 수 표시
- [ ] Job 통계 표시

---

## Phase 6: 전체 워크플로우 테스트 ✅

### 6.1 테스트 FDS 파일 생성
**Windows PC에서:**
```powershell
# 테스트 프로젝트 생성
$testPath = "C:\FDS_Share\FDS_Input\test_case_001"
New-Item -ItemType Directory -Path $testPath -Force

# 간단한 FDS 파일 생성
@"
&HEAD CHID='test_case_001', TITLE='Test Case 001' /
&TIME T_END=10.0 /
&MESH IJK=10,10,10, XB=0.0,1.0,0.0,1.0,0.0,1.0 /
&SURF ID='FIRE', HRRPUA=1000. /
&VENT XB=0.4,0.6,0.4,0.6,0.0,0.0, SURF_ID='FIRE' /
&TAIL /
"@ | Out-File -FilePath "$testPath\test_case_001.fds" -Encoding ASCII

# 파일 확인
Get-ChildItem $testPath
```

### 6.2 처리 과정 모니터링
**Ubuntu에서:**
```bash
# Scheduler 로그 실시간 확인
docker service logs -f fds-orchestrator_scheduler

# 별도 터미널에서 폴더 모니터링
watch -n 2 'ls -la /mnt/fds_share/FDS_*/'

# Redis 큐 확인
docker exec $(docker ps -q -f name=redis) redis-cli LLEN fds_job_queue

# Worker 로그 확인
docker service logs -f fds-orchestrator_worker
```

**체크포인트:**
- [ ] Scheduler가 파일 감지
- [ ] Input → Calculating 이동 확인
- [ ] Worker가 작업 시작
- [ ] FDS 실행 로그 확인

### 6.3 결과 확인
```bash
# 결과 폴더 확인
ls -la /mnt/fds_share/FDS_Result/

# Windows에서도 확인
Get-ChildItem C:\FDS_Share\FDS_Result\
```

**체크포인트:**
- [ ] Result 폴더에 결과 생성
- [ ] 대시보드에서 Completed 상태
- [ ] 에러 없이 완료

---

## Phase 7: 로그 및 에러 확인 ✅

### 7.1 시스템 로그 수집
```bash
# 모든 서비스 로그 저장
mkdir ~/fds_logs
docker service logs fds-orchestrator_scheduler > ~/fds_logs/scheduler.log 2>&1
docker service logs fds-orchestrator_worker > ~/fds_logs/worker.log 2>&1
docker service logs fds-orchestrator_monitor > ~/fds_logs/monitor.log 2>&1

# 로그 분석
grep ERROR ~/fds_logs/*.log
grep WARNING ~/fds_logs/*.log
```

### 7.2 일반적인 문제 확인
```bash
# 디스크 공간
df -h

# 메모리 사용량
free -h

# Docker 리소스
docker system df
```

**체크포인트:**
- [ ] 치명적 에러 없음
- [ ] 리소스 여유 확인

---

## 테스트 완료 체크리스트

### 기능 테스트 ✅
- [ ] SMB 공유 정상 작동
- [ ] 파일 자동 감지 및 이동
- [ ] FDS 실행 (Worker 있는 경우)
- [ ] 결과 파일 생성
- [ ] 웹 대시보드 정상 작동

### 성능 테스트 ✅
- [ ] 다중 파일 처리
- [ ] 동시 작업 처리
- [ ] 리소스 사용률 적정

### 안정성 테스트 ✅
- [ ] 서비스 재시작 후 정상 작동
- [ ] 네트워크 일시 단절 복구
- [ ] 에러 발생 시 적절한 처리

---

## 문제 발생 시 대응

### 1. SMB 연결 실패
```bash
# 상세 디버그
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/test -o username=USER,vers=3.0,sec=ntlmssp -v

# 다른 프로토콜 버전 시도
vers=2.0 또는 vers=1.0
```

### 2. Docker 서비스 실패
```bash
# 서비스 재배포
docker service update --force fds-orchestrator_scheduler

# 스택 재배포
docker stack rm fds-orchestrator
docker stack deploy -c docker-compose.yml fds-orchestrator
```

### 3. FDS 실행 실패
```bash
# Worker 컨테이너 접속
docker exec -it $(docker ps -q -f name=worker) /bin/bash

# FDS 경로 확인
which fds
ls -la /usr/local/bin/fds
```

---

## 다음 단계

1. **Worker 노드 추가** (선택사항)
2. **프로덕션 설정**
   - Docker Secrets 적용
   - 자동 백업 설정
   - 모니터링 강화

3. **성능 최적화**
   - Worker 수 조정
   - 리소스 제한 튜닝