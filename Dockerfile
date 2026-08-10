# render.com(및 여느 Docker 호스트)용 배포 이미지. 이 서버는 원래 Windows PowerShell 5.1 로컬앱으로
# 만들어졌는데, PowerShell Core(pwsh)는 Windows/Linux 양쪽에서 거의 같은 코드가 그대로 돌아가므로
# 코드 전체를 다시 짜는 대신(Node/Python 포팅은 이전에 보류함) 이 이미지 안에서 pwsh로 실행한다.
# mcr.microsoft.com/powershell 이미지는 MS가 폐기(deprecated)했음(2026-08-10, 빌드 실패로 발견) —
# 현재 공식 안내는 pwsh가 포함된 .NET SDK 이미지를 쓰는 것. SDK 전체라 이미지가 큰 편이지만
# (개발/테스트용으로 안내되는 이미지) 신뢰도를 위해 우선 이걸로 확실히 띄운다.
FROM mcr.microsoft.com/dotnet/sdk:9.0

# lib.ps1이 SEC/DART 호출에 curl을 직접 쓰므로 설치해둔다(베이스 이미지엔 기본 포함 안 될 수 있음).
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# DART(금융감독원) 서버가 오래된 TLS 설정을 쓰는지, Debian bookworm의 OpenSSL 3.x 기본 보안레벨
# (SECLEVEL=2)에서 "SSL connection could not be established"로 연결 자체가 거부됨(2026-08-10,
# render.com 배포 후 로그에서 발견 — Windows에서는 SChannel이 더 관대해서 로컬에선 문제없었음).
# 시스템 OpenSSL 설정의 CipherString SECLEVEL을 1로 낮춰 우회한다(정확한 줄 형식이 이미지마다
# 다를 수 있어 SECLEVEL=2가 있는 줄이면 넓게 매칭하고, 빌드 시점에 실제로 바뀌었는지 검증해
# 조용히 안 먹는 걸 방지한다).
RUN sed -i 's/SECLEVEL=2/SECLEVEL=1/' /etc/ssl/openssl.cnf \
    && grep -q "SECLEVEL=1" /etc/ssl/openssl.cnf

ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

WORKDIR /app
COPY . .

# render.com이 컨테이너에 $PORT를 주입하면 config.ps1이 이를 읽어 그 포트로 바인딩한다.
EXPOSE 3477

CMD ["pwsh", "-NoProfile", "-File", "server.ps1"]
