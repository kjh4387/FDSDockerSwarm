# Windows SMB 공유 - 자격 증명 없이 설정하기

## 방법 1: Everyone 권한으로 설정 (권장)

### 1.1 공유 폴더 권한 설정

1. **파일 탐색기에서 설정**
   - `C:\FDS_Share` 폴더 우클릭
   - "속성" → "공유" 탭
   - "고급 공유" 클릭
   - "이 폴더 공유" 체크
   - "권한" 클릭
   - "Everyone" 추가 (없으면 "추가" → "Everyone" 입력)
   - "Everyone"에 대해 "모든 권한" 체크
   - "확인"

2. **보안 탭 설정**
   - "보안" 탭으로 이동
   - "편집" 클릭
   - "추가" → "Everyone" 입력 → "확인"
   - "Everyone"에 대해 "수정" 또는 "모든 권한" 체크
   - "확인"

### 1.2 PowerShell로 설정
```powershell
# 관리자 권한으로 실행

# 기존 공유 제거
Remove-SmbShare -Name "FDS_Share" -Force -ErrorAction SilentlyContinue

# Everyone 권한으로 공유 생성
New-SmbShare -Name "FDS_Share" -Path "C:\FDS_Share" -FullAccess "Everyone"

# NTFS 권한 설정
$acl = Get-Acl "C:\FDS_Share"
$permission = "Everyone","FullControl","ContainerInherit,ObjectInherit","None","Allow"
$accessRule = New-Object System.Security.AccessControl.FileSystemAccessRule $permission
$acl.SetAccessRule($accessRule)
Set-Acl "C:\FDS_Share" $acl
```

## 방법 2: Guest 계정 활성화

### 2.1 Guest 계정 활성화
```powershell
# 관리자 권한으로 실행

# Guest 계정 활성화
net user Guest /active:yes

# Guest 계정 비밀번호 제거
net user Guest ""
```

### 2.2 로컬 보안 정책 설정
```powershell
# 로컬 보안 정책 열기
secpol.msc
```

설정 경로:
1. "로컬 정책" → "사용자 권한 할당"
2. "네트워크에서 이 컴퓨터 액세스 거부"
   - Guest 제거 (있으면)

3. "로컬 정책" → "보안 옵션"
4. "계정: Guest 계정 상태" → "사용"
5. "네트워크 액세스: 로컬 계정의 공유 및 보안 모델" → "Guest 전용"

### 2.3 레지스트리 설정 (선택사항)
```powershell
# 관리자 권한으로 실행

# Guest 액세스 허용
reg add "HKLM\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters" /v AllowInsecureGuestAuth /t REG_DWORD /d 1 /f

# 재부팅 필요
```

## 방법 3: 그룹 정책으로 익명 액세스 허용

### 3.1 그룹 정책 편집기
```powershell
# 그룹 정책 편집기 실행
gpedit.msc
```

설정 경로:
1. "컴퓨터 구성" → "관리 템플릿" → "네트워크" → "Lanman 워크스테이션"
2. "안전하지 않은 게스트 로그온 사용" → "사용"

## Ubuntu/Linux에서 연결하기

### Guest/익명 연결
```bash
# 방법 1: Guest 사용
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o guest,uid=1000,gid=1000,iocharset=utf8

# 방법 2: 빈 사용자명/비밀번호
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o username=guest,password=,uid=1000,gid=1000,iocharset=utf8

# 방법 3: 익명 연결
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o sec=none,uid=1000,gid=1000,iocharset=utf8
```

### fstab 설정 (영구 마운트)
```bash
# /etc/fstab에 추가
//WINDOWS_IP/FDS_Share /mnt/fds_share cifs guest,uid=1000,gid=1000,iocharset=utf8,_netdev 0 0
```

## Docker 환경 변수 수정

`.env` 파일 수정:
```bash
# SMB Configuration
SMB_SERVER=192.168.1.100     # Windows Main Computer IP
SMB_SHARE=FDS_Share
SMB_USER=guest               # 또는 빈 문자열
SMB_PASSWORD=                # 빈 문자열

# 또는 docker-compose.yml에서 직접 설정
```

## 테스트

### Windows에서 테스트
```powershell
# 로컬 테스트
net use * /delete /y
net use \\localhost\FDS_Share
dir \\localhost\FDS_Share
```

### Ubuntu에서 테스트
```bash
# 임시 마운트 테스트
sudo mkdir -p /mnt/test
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/test -o guest
ls -la /mnt/test
sudo umount /mnt/test
```

## 주의사항

1. **보안 위험**: 자격 증명 없는 공유는 네트워크의 모든 사용자가 접근 가능
2. **회사 정책**: 회사 보안 정책에 위배되지 않는지 확인 필요
3. **방화벽**: SMB 포트(445)가 열려있어야 함

## 문제 해결

### "액세스가 거부되었습니다" 오류
```powershell
# SMB1 프로토콜 활성화 (비권장, 임시 해결책)
Enable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol

# 또는 SMB 서명 비활성화
Set-SmbServerConfiguration -RequireSecuritySignature $false -Force
```

### Ubuntu에서 연결 실패
```bash
# SMB 프로토콜 버전 명시
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o guest,vers=3.0,uid=1000,gid=1000

# 또는 낮은 버전 시도
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o guest,vers=2.0,uid=1000,gid=1000
```

## 권장 설정

회사 내부망에서 가장 간단한 방법:
1. Everyone 권한으로 공유 설정 (방법 1)
2. Ubuntu에서 guest 옵션으로 마운트
3. Docker 환경변수에서 SMB_USER=guest, SMB_PASSWORD= (빈값)