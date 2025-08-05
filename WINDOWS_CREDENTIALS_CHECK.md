# Windows 네트워크 자격 증명 확인 방법

## 1. 현재 Windows 사용자 정보 확인

### 1.1 명령 프롬프트에서 확인
```cmd
# 현재 로그인한 사용자명
whoami

# 도메인\사용자명 형식으로 확인
echo %USERDOMAIN%\%USERNAME%

# 컴퓨터 이름 확인
hostname
```

### 1.2 PowerShell에서 확인
```powershell
# 현재 사용자 정보
[System.Security.Principal.WindowsIdentity]::GetCurrent().Name

# 환경 변수로 확인
$env:USERNAME
$env:USERDOMAIN
$env:COMPUTERNAME

# 상세 정보
Get-WmiObject -Class Win32_UserAccount | Where-Object {$_.Name -eq $env:USERNAME}
```

## 2. 로컬 사용자 계정 확인

### 2.1 GUI로 확인
1. Windows + R → `lusrmgr.msc` 실행
2. "사용자" 폴더 클릭
3. 현재 시스템의 모든 사용자 계정 목록 확인

### 2.2 명령어로 확인
```cmd
# 모든 로컬 사용자 목록
net user

# 특정 사용자 상세 정보
net user USERNAME
```

```powershell
# PowerShell로 로컬 사용자 확인
Get-LocalUser

# 활성화된 사용자만 확인
Get-LocalUser | Where-Object Enabled -eq $true
```

## 3. 저장된 네트워크 자격 증명 확인

### 3.1 자격 증명 관리자 (GUI)
1. Windows + R → `control /name Microsoft.CredentialManager` 실행
2. 또는 제어판 → 사용자 계정 → 자격 증명 관리자
3. "Windows 자격 증명" 탭에서 저장된 네트워크 자격 증명 확인

### 3.2 명령어로 확인
```cmd
# 저장된 자격 증명 목록
cmdkey /list

# 현재 네트워크 연결 확인
net use
```

## 4. 현재 SMB 공유 연결 확인

```cmd
# 현재 연결된 공유 확인
net use

# 특정 공유의 연결 정보
net use \\COMPUTERNAME\SHARENAME
```

```powershell
# SMB 공유 연결 상태
Get-SmbConnection

# SMB 공유 세션 확인
Get-SmbSession
```

## 5. Active Directory 환경인 경우

### 5.1 도메인 사용자 정보
```cmd
# 도메인 사용자 정보
whoami /all

# 도메인 그룹 멤버십
whoami /groups
```

### 5.2 도메인 컨트롤러 확인
```cmd
# 도메인 컨트롤러 정보
echo %LOGONSERVER%

# 도메인 정보
systeminfo | findstr /B /C:"Domain"
```

## 6. 네트워크 공유 시 사용할 자격 증명 결정

### 옵션 1: 현재 Windows 로그인 계정 사용
```bash
# Ubuntu에서 SMB 마운트 시
SMB_USER=DOMAIN\USERNAME  # 또는 COMPUTERNAME\USERNAME
SMB_PASSWORD=YourWindowsPassword
```

### 옵션 2: 전용 로컬 계정 생성 (권장)
```powershell
# 관리자 권한으로 실행
$Password = ConvertTo-SecureString "FDSPassword123!" -AsPlainText -Force
New-LocalUser -Name "FDS_User" -Password $Password -Description "FDS Share User"

# 사용자 그룹에 추가
Add-LocalGroupMember -Group "Users" -Member "FDS_User"
```

### 옵션 3: 기존 계정 확인 후 사용
```powershell
# 현재 계정의 전체 이름 확인
Get-LocalUser -Name $env:USERNAME | Select-Object Name, FullName, Description, Enabled
```

## 7. 비밀번호 관련 주의사항

### 비밀번호를 모르는 경우:
1. **현재 로그인 계정**: Windows에 로그인할 때 사용하는 비밀번호
2. **도메인 계정**: 회사 IT 부서에 문의
3. **로컬 계정**: 관리자 권한으로 재설정 가능

### 비밀번호 재설정 (관리자 권한 필요)
```powershell
# 로컬 사용자 비밀번호 변경
$Password = ConvertTo-SecureString "NewPassword123!" -AsPlainText -Force
Set-LocalUser -Name "USERNAME" -Password $Password
```

## 8. SMB 공유 테스트

### Windows에서 테스트
```cmd
# 자격 증명으로 연결 테스트
net use \\localhost\FDS_Share /user:COMPUTERNAME\USERNAME
```

### Ubuntu에서 테스트할 자격 증명 형식
```bash
# 로컬 계정
SMB_USER=USERNAME
SMB_PASSWORD=YourPassword

# 도메인 계정
SMB_USER=DOMAIN\\USERNAME  # 백슬래시 두 개
SMB_PASSWORD=YourDomainPassword

# 컴퓨터명 포함
SMB_USER=COMPUTERNAME\\USERNAME
SMB_PASSWORD=YourPassword
```

## 추천 방법

1. **개발/테스트**: 현재 Windows 로그인 계정 사용
2. **프로덕션**: FDS 전용 로컬 계정 생성
3. **보안**: Docker Secrets나 환경 변수로 관리

가장 간단한 방법은 현재 Windows에 로그인할 때 사용하는 계정명과 비밀번호를 그대로 사용하는 것입니다.