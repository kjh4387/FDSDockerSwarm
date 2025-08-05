# FDS Orchestrator - Docker Swarm Based FDS Simulation Manager

## 개요

Docker Swarm을 사용하여 FDS (Fire Dynamics Simulator) 시뮬레이션을 분산 처리하는 시스템입니다.

## 시스템 구성 요소

- **Scheduler**: FDS_Input 폴더를 모니터링하고 새 프로젝트를 작업 큐에 추가
- **Worker**: Redis 큐에서 작업을 가져와 FDS 시뮬레이션 실행
- **Monitor**: 웹 기반 대시보드로 시스템 상태 모니터링
- **Redis**: 작업 큐 및 상태 정보 저장

## 설치 및 설정

### 1. 사전 요구사항

**Ubuntu Manager (Orchestrator)**:
- Docker 설치
- SMB 클라이언트 도구 (cifs-utils)

**Windows Workers**:
- Docker Desktop for Windows
- SMB 네트워크 드라이브 접근

### 2. SMB 공유 설정

메인 컴퓨터에서:
```bash
# 공유 폴더 생성
mkdir -p /path/to/share/FDS_Input
mkdir -p /path/to/share/FDS_Calculating
mkdir -p /path/to/share/FDS_Result

# SMB 공유 설정 (Samba 사용 시)
sudo apt install samba
# /etc/samba/smb.conf 편집하여 공유 추가
```

### 3. Ubuntu Manager 설정

```bash
# 프로젝트 클론 또는 다운로드
cd fds-orchestrator

# 환경 설정
cp .env.example .env
# .env 파일 편집하여 SMB 정보 입력

# SMB 마운트
sudo mkdir -p /mnt/fds_share
sudo mount -t cifs //SMB_SERVER/SMB_SHARE /mnt/fds_share \
  -o username=USER,password=PASS,uid=$(id -u),gid=$(id -g)

# Swarm 초기화
chmod +x scripts/*.sh
./scripts/init-swarm.sh
```

### 4. Windows Worker 설정

각 Windows 워커에서:

1. Docker Desktop 설치 및 실행
2. PowerShell (관리자 권한):
```powershell
# Swarm 참가 (init-swarm.sh 실행 후 생성된 명령 사용)
docker swarm join --token WORKER_TOKEN MANAGER_IP:2377

# SMB 드라이브 마운트
net use Z: \\SMB_SERVER\SMB_SHARE /user:USERNAME PASSWORD
```

### 5. 스택 배포

Ubuntu Manager에서:
```bash
./scripts/deploy.sh
```

## 사용 방법

### 1. FDS 프로젝트 제출

1. Pyrosim에서 FDS 프로젝트를 Export
2. 프로젝트 폴더를 `FDS_Input` 디렉토리에 복사
3. 시스템이 자동으로 프로젝트를 감지하고 처리 시작

### 2. 모니터링

웹 브라우저에서 `http://MANAGER_IP:8080` 접속

### 3. 결과 확인

완료된 시뮬레이션 결과는 `FDS_Result` 폴더에서 확인

## 운영 명령어

### 서비스 상태 확인
```bash
docker service ls
docker service ps fds-orchestrator_worker
```

### 로그 확인
```bash
docker service logs -f fds-orchestrator_scheduler
docker service logs -f fds-orchestrator_worker
docker service logs -f fds-orchestrator_monitor
```

### Worker 스케일링
```bash
# Worker 수 조정
docker service scale fds-orchestrator_worker=6
```

### 서비스 업데이트
```bash
# 이미지 재빌드 및 업데이트
docker-compose build worker
docker service update --image fds-worker:latest fds-orchestrator_worker
```

## 문제 해결

### Worker가 작업을 처리하지 않음
1. Worker 로그 확인
2. SMB 마운트 상태 확인
3. Redis 연결 상태 확인

### FDS 실행 실패
1. FDS 설치 상태 확인
2. 입력 파일 유효성 확인
3. 디스크 공간 확인

### 네트워크 문제
1. 방화벽 설정 확인 (포트 2377, 7946, 4789)
2. SMB 접근 권한 확인

## 시스템 아키텍처

```
┌─────────────────┐     ┌──────────────────┐     ┌─────────────────┐
│  Main Computer  │────▶│ Ubuntu Manager   │────▶│ Windows Workers │
│  (Pyrosim+SMB)  │     │ (Docker Swarm)   │     │ (Docker+FDS)    │
└─────────────────┘     └──────────────────┘     └─────────────────┘
         │                       │                         │
         └───────────────────────┴─────────────────────────┘
                          SMB Network Share
```

## 라이선스

이 프로젝트는 FDS 라이선스 조건을 준수하여 사용해야 합니다.