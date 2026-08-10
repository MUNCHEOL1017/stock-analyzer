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

# DART(금융감독원) 서버가 오래된 TLS 설정을 쓰는지, 기본 OpenSSL 보안레벨(SECLEVEL=2)에서
# "SSL connection could not be established"로 연결 자체가 거부됨(2026-08-10, render.com 배포 후
# 로그에서 발견 — Windows는 SChannel이 더 관대해서 로컬에선 문제없었음). 기존 /etc/ssl/openssl.cnf를
# sed로 patch하려 했더니 이 베이스 이미지엔 기대한 줄 형식이 없어 빌드가 실패했다(2026-08-10) —
# 기존 파일 형식을 추측하는 대신, 완전히 독립된 설정 파일을 만들어 OPENSSL_CONF로 지정하는 방식으로
# 바꿔 베이스 이미지가 뭐든 항상 SECLEVEL=1이 적용되게 한다.
RUN mkdir -p /etc/ssl-custom && printf '%s\n' \
    'openssl_conf = default_conf' \
    '' \
    '[default_conf]' \
    'ssl_conf = ssl_sect' \
    '' \
    '[ssl_sect]' \
    'system_default = system_default_sect' \
    '' \
    '[system_default_sect]' \
    'CipherString = DEFAULT@SECLEVEL=1' \
    > /etc/ssl-custom/openssl.cnf
ENV OPENSSL_CONF=/etc/ssl-custom/openssl.cnf

ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

WORKDIR /app
COPY . .

# render.com이 컨테이너에 $PORT를 주입하면 config.ps1이 이를 읽어 그 포트로 바인딩한다.
EXPOSE 3477

CMD ["pwsh", "-NoProfile", "-File", "server.ps1"]
