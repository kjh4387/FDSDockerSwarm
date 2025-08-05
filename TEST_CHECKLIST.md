# FDS Orchestrator 테스트 체크리스트

## 🔍 실시간 진행 상황 추적

### 현재 단계: [ Phase 1 / 7 ]
진행률: ▰▰▱▱▱▱▱▱▱▱ 20%

---

## Phase별 진행 상황

### ✅ Phase 1: Windows 호스트 PC 설정
- [ ] IP 주소 기록: `_____________`
- [ ] 사용자명 기록: `_____________`
- [ ] setup-windows-host.ps1 실행
- [ ] SMB 공유 생성 확인
- [ ] generated.env 파일 생성
- [ ] 자격 증명 정보 기록

**문제 발생 시:**
```powershell
# SMB 공유 수동 생성
New-SmbShare -Name "FDS_Share" -Path "C:\FDS_Share" -FullAccess "Everyone"
```

---

### ⏳ Phase 2: Ubuntu Orchestrator 설정
- [ ] Ubuntu 서버 IP: `_____________`
- [ ] SSH 접속 성공
- [ ] 네트워크 연결 확인 (ping)
- [ ] 프로젝트 파일 전송
- [ ] generated.env 파일 전송
- [ ] setup-ubuntu-orchestrator.sh 실행

**진행 상태 명령어:**
```bash
# 실시간 확인
tail -f /var/log/syslog | grep docker
```

---

### ⏳ Phase 3: SMB 연결 테스트
- [ ] 수동 마운트 성공
- [ ] 파일 읽기/쓰기 테스트
- [ ] 영구 마운트 설정
- [ ] /mnt/fds_share 접근 확인

**빠른 테스트:**
```bash
# SMB 연결 상태
smbclient -L //WINDOWS_IP -U USERNAME
```

---

### ⏳ Phase 4: Docker Swarm 배포
- [ ] Swarm 초기화 확인
- [ ] 이미지 빌드 (3개)
  - [ ] fds-scheduler
  - [ ] fds-worker
  - [ ] fds-monitor
- [ ] 스택 배포
- [ ] 서비스 상태 확인

**서비스 상태 대시보드:**
```bash
# 실시간 모니터링
watch -n 2 'docker service ls && echo && docker service ps fds-orchestrator_scheduler'
```

---

### ⏳ Phase 5: 웹 대시보드
- [ ] 포트 8080 열림 확인
- [ ] 브라우저 접속: `http://_______:8080`
- [ ] 시스템 상태 표시
- [ ] 자동 새로고침 작동

---

### ⏳ Phase 6: 워크플로우 테스트
- [ ] 테스트 FDS 파일 생성
- [ ] Input 폴더에 복사
- [ ] Scheduler 감지 (30초 이내)
- [ ] Calculating으로 이동
- [ ] Worker 처리 시작
- [ ] Result 폴더에 결과

**모니터링 명령어 세트:**
```bash
# Terminal 1: Scheduler 로그
docker service logs -f fds-orchestrator_scheduler

# Terminal 2: 폴더 상태
watch -n 2 'ls -la /mnt/fds_share/FDS_*/ | head -20'

# Terminal 3: Redis 큐
watch -n 2 'docker exec $(docker ps -q -f name=redis) redis-cli LLEN fds_job_queue'
```

---

### ⏳ Phase 7: 로그 분석
- [ ] 에러 로그 확인
- [ ] 경고 메시지 검토
- [ ] 성능 지표 수집
- [ ] 리소스 사용률 확인

---

## 🚨 즉시 조치 필요 항목

### 발생 가능한 문제와 해결책

#### 1. "SMB 마운트 실패"
```bash
# 즉시 해결
sudo apt install cifs-utils
sudo mount -t cifs //IP/FDS_Share /mnt/test -o vers=2.0,username=USER
```

#### 2. "Docker 서비스 시작 안됨"
```bash
# 즉시 해결
docker service logs fds-orchestrator_scheduler --tail 50
docker service update --force fds-orchestrator_scheduler
```

#### 3. "웹 대시보드 접속 불가"
```bash
# 포트 확인
sudo ufw allow 8080
docker port $(docker ps -q -f name=monitor)
```

---

## 📊 성공 지표

### 최소 요구사항 달성
- [ ] 파일 자동 처리 작동
- [ ] 웹 대시보드 접속 가능
- [ ] 에러 없이 1개 작업 완료

### 권장 요구사항 달성
- [ ] 3개 이상 동시 처리
- [ ] 모든 로그 정상
- [ ] 재시작 후 정상 작동

---

## 💡 빠른 상태 확인 명령어

```bash
# 전체 시스템 상태 (한 줄로)
echo "=== FDS Status ===" && \
docker service ls | grep fds && \
echo "Queue:" $(docker exec $(docker ps -q -f name=redis) redis-cli LLEN fds_job_queue) && \
echo "Mount:" $(mount | grep -c fds_share) && \
echo "Web:" $(curl -s -o /dev/null -w "%{http_code}" localhost:8080)
```

---

## 📝 테스트 로그

### 시작 시간: `____:____`
### 종료 시간: `____:____`

### 주요 이슈:
1. _________________________________
2. _________________________________
3. _________________________________

### 해결 방법:
1. _________________________________
2. _________________________________
3. _________________________________

---

## 🎯 최종 결과

- [ ] **모든 테스트 통과**
- [ ] **부분 성공** (작동하나 이슈 있음)
- [ ] **실패** (주요 기능 작동 안함)

### 다음 단계:
- [ ] Worker 노드 추가
- [ ] 프로덕션 환경 구성
- [ ] 보안 강화 (Docker Secrets)