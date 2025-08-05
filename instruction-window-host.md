# FDS Orchestrator - Windows 환경 설치 가이드

## 시스템 구성

- **메인 컴퓨터 (Windows)**: Pyrosim 실행 및 SMB 공유 제공
- **Ubuntu Server**: Docker Swarm Manager 및 오케스트레이터
- **Worker 노드들 (Windows)**: FDS 시뮬레이션 실행

## 1. Windows 메인 컴퓨터 설정

### 1.1 공유 폴더 생성

```powershell
# PowerShell (관리자 권한)
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Input" -Force
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Calculating" -Force
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Result" -Force
```

### 1.2 Windows 공유 설정

1. **파일 탐색기에서 공유 설정**:
   - `C:\FDS_Share` 폴더 우클릭
   - "속성" → "공유" 탭
   - "고급 공유" 클릭
   - "이 폴더 공유" 체크
   - 공유 이름: `FDS_Share`
   - "권한" 클릭하여 읽기/쓰기 권한 설정

2. **PowerShell로 공유 설정** (선택사항):
```powershell
# 공유 생성
New-SmbShare -Name "FDS_Share" -Path "C:\FDS_Share" -FullAccess "Everyone"

# 또는 특정 사용자만 접근 허용
New-SmbShare -Name "FDS_Share" -Path "C:\FDS_Share" -FullAccess "FDS_User"
```

### 1.3 공유 접근용 사용자 생성 (권장)

```powershell
# 로컬 사용자 생성
$Password = ConvertTo-SecureString "YourSecurePassword123!" -AsPlainText -Force
New-LocalUser -Name "FDS_User" -Password $Password -Description "FDS Share User"

# 사용자 그룹에 추가
Add-LocalGroupMember -Group "Users" -Member "FDS_User"
```

### 1.4 방화벽 설정

```powershell
# SMB 포트 허용 (필요한 경우)
New-NetFirewallRule -DisplayName "SMB-In" -Direction Inbound -Protocol TCP -LocalPort 445 -Action Allow
```

## 2. Ubuntu Orchestrator 설정

### 2.1 필수 패키지 설치

```bash
# Docker 설치
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# SMB 클라이언트 도구 설치
sudo apt update
sudo apt install -y cifs-utils
```

### 2.2 SMB 마운트 설정

```bash
# 마운트 포인트 생성
sudo mkdir -p /mnt/fds_share

# 자격 증명 파일 생성 (보안을 위해)
sudo nano /etc/samba/credentials

# 파일 내용:
# username=FDS_User
# password=YourSecurePassword123!
# domain=WORKGROUP

# 권한 설정
sudo chmod 600 /etc/samba/credentials

# 테스트 마운트
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o credentials=/etc/samba/credentials,uid=1000,gid=1000,iocharset=utf8
```

### 2.3 자동 마운트 설정 (선택사항)

```bash
# /etc/fstab 편집
sudo nano /etc/fstab

# 다음 줄 추가:
//WINDOWS_IP/FDS_Share /mnt/fds_share cifs credentials=/etc/samba/credentials,uid=1000,gid=1000,iocharset=utf8,_netdev 0 0
```

### 2.4 Docker Swarm 초기화 및 스택 배포

```bash
# 프로젝트 다운로드
git clone [repository] fds-orchestrator
cd fds-orchestrator

# 환경 설정
cp .env.example .env
nano .env
```

`.env` 파일 예시:
```env
# SMB Configuration
SMB_SERVER=192.168.1.100     # Windows 메인 컴퓨터 IP
SMB_SHARE=FDS_Share
SMB_USER=FDS_User
SMB_PASSWORD=YourSecurePassword123!

# Local mount path on host machines
SMB_MOUNT_PATH=/mnt/fds_share

# Redis Configuration
REDIS_PORT=6379

# Worker Configuration
WORKER_REPLICAS=4
WORKER_CPU_LIMIT=2
WORKER_MEMORY_LIMIT=4G
```

```bash
# Swarm 초기화
chmod +x scripts/*.sh
./scripts/init-swarm.sh

# 스택 배포
./scripts/deploy.sh
```

## 3. Windows Worker 노드 설정

### 3.1 각 Windows Worker에서

1. **Docker Desktop 설치**
   - https://www.docker.com/products/docker-desktop/ 에서 다운로드
   - 설치 후 재시작

2. **Docker 설정**
   - Docker Desktop 설정 → General → "Expose daemon on tcp://localhost:2375 without TLS" 체크
   - Resources → File Sharing → C:\ 드라이브 추가

3. **SMB 공유 마운트**
```powershell
# PowerShell (관리자 권한)
# 네트워크 드라이브 연결
net use Z: \\WINDOWS_MAIN_IP\FDS_Share /user:FDS_User YourSecurePassword123!

# 또는 GUI로 네트워크 드라이브 연결
```

4. **Docker용 마운트 경로 생성**
```powershell
# 심볼릭 링크 생성 (관리자 권한 필요)
New-Item -ItemType Directory -Path "C:\mnt" -Force
cmd /c mklink /D C:\mnt\fds_share Z:\
```

5. **Swarm 참가**
```powershell
# Ubuntu Manager에서 받은 토큰으로 실행
docker swarm join --token SWMTKN-1-xxxxx UBUNTU_MANAGER_IP:2377
```

## 4. 시스템 사용 방법

### 4.1 FDS 프로젝트 제출

Windows 메인 컴퓨터에서:
1. Pyrosim에서 FDS 프로젝트 생성
2. File → Export → FDS 선택
3. 저장 위치: `C:\FDS_Share\FDS_Input\프로젝트명\`
4. 폴더 전체가 Input 디렉토리에 들어가면 자동으로 처리 시작

### 4.2 모니터링

웹 브라우저에서: `http://UBUNTU_MANAGER_IP:8080`

### 4.3 결과 확인

Windows 메인 컴퓨터에서:
- 완료된 결과: `C:\FDS_Share\FDS_Result\프로젝트명\`
- Pyrosim에서 결과 폴더를 직접 열어서 확인 가능

## 5. 문제 해결

### Windows 공유 접근 문제

1. **Windows Defender 방화벽 확인**
```powershell
# 파일 및 프린터 공유 허용 확인
Get-NetFirewallRule -DisplayGroup "File and Printer Sharing"
```

2. **네트워크 프로필 확인**
```powershell
# 네트워크를 Private으로 설정
Set-NetConnectionProfile -NetworkCategory Private
```

3. **SMB 버전 확인**
```powershell
# SMB1 비활성화 확인 (보안상 권장)
Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol
```

### Ubuntu에서 마운트 실패

```bash
# 디버그 모드로 마운트 시도
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o credentials=/etc/samba/credentials,vers=3.0,uid=1000,gid=1000 -v

# SMB 버전 명시적 지정 (2.0, 2.1, 3.0 등)
```

### Worker 노드 연결 문제

Windows Worker에서:
```powershell
# Docker 서비스 상태 확인
Get-Service Docker

# Docker 정보 확인
docker info

# Swarm 노드 상태 확인 (Manager에서)
docker node ls
```

## 6. 성능 최적화

### Windows 공유 최적화

1. **대용량 파일 전송 최적화**
```powershell
# PowerShell (관리자 권한)
Set-SmbServerConfiguration -EnableOplocks $true -Force
Set-SmbServerConfiguration -EnableLeasing $true -Force
```

2. **동시 연결 수 증가**
```powershell
Set-SmbServerConfiguration -MaxSessionPerConnection 16384 -Force
```

### 네트워크 대역폭 관리

대용량 결과 파일 처리 시:
- 결과 파일 압축 옵션 고려
- 네트워크 대역폭 모니터링
- 필요시 10Gb 이더넷 사용

## 7. 보안 고려사항

1. **전용 사용자 계정 사용**
   - FDS 전용 사용자로만 공유 접근
   - 강력한 비밀번호 사용

2. **네트워크 격리**
   - 가능하면 전용 VLAN 사용
   - 방화벽으로 접근 제한

3. **정기적인 로그 확인**
```powershell
# Windows 이벤트 로그 확인
Get-EventLog -LogName Security -Newest 100 | Where-Object {$_.EventID -eq 4624}
```