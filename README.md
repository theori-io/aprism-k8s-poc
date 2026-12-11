aprism-k8s
==========

aprism을 온프렘 고객사 Kubernetes 클러스터에 배포하는 Helm 차트입니다
(`charts/aprism`). [aprism-ops `onprem/`][onprem]의 compose 번들과 같은 구성을
k8s 리소스로 옮겼고, 사이트마다 다른 값은 values 파일 하나에 모읍니다
(`group_vars/<site>.yml` 대응).

[onprem]: https://github.com/theori-io/aprism-ops/tree/main/onprem


구성
----

| 리소스 | 이미지 (`values`) | 포트 | 비고 |
| --- | --- | --- | --- |
| `postgres` (StatefulSet) | `aprism-postgresql` (`postgresql`) | 5432 | PostgreSQL 18 + pg_cron, TLS |
| `triton` | `aios-aprism-identifier` (`triton`) | 8000 | nl-identifier NER, GPU |
| `inference-api` | `aprism-inference-api` (`inferenceApi`) | 8080 | Triton 클라이언트 빌드 |
| `agent-server` | `aprism-agent-server` (`agentServer`) | 8579 / 8580 | 8579 공개, 8580 내부 API |
| `api-server` | `aprism-api` (`apiServer`) | 8000 | 콘솔 API |
| `extension-server` | `aprism-extension-server` (`extensionServer`) | 4123 | 브라우저 확장 백엔드 |
| `radar` | `aprism-radar` (`radar`) | – | 단일 인스턴스 |
| `console` | `aprism-console` (`console`) | 8080 | 정적 SPA (nginx) |
| `attachments` | nginx (`attachments`) | 8080 | 첨부파일 다운로드 |
| `aprism-migrate` (Job) | `aprism-api` | – | 설치 후 / 업그레이드 전 hook |

공개 호스트는 `domain`에서 정해집니다. 콘솔은 `<domain>`, 나머지는
`api.` / `agent.` / `extension.` / `attachments.<domain>`이며
`hosts.<이름>`으로 하나씩 바꿀 수 있습니다.

이미지는 `<image.registry>/<repository>:<image.tag>`입니다. 컴포넌트별
`image.tag`가 있으면 그것이 우선하고, repository에 `/`가 들어 있으면
레지스트리를 붙이지 않습니다. Triton은 aprism과 버전이 따로라
`triton.image.tag`를 반드시 지정해야 합니다.

리소스 이름은 고정입니다 (`agent-server`, `inference-api` …). 마이그레이션이
inference-api 주소를 DB에 저장하기 때문이고, 그래서 **네임스페이스 하나에
릴리스 하나**만 둡니다.


클러스터 요구사항
-----------------

 -  Helm 3, ingress-nginx (다른 컨트롤러면 `ingress.annotations` 조정)
 -  RWX StorageClass (첨부파일: agent-server, api-server, inference-api,
    attachments가 함께 씀), RWO StorageClass (PostgreSQL)
 -  GPU 노드와 NVIDIA device plugin (Triton)
 -  이미지를 받을 레지스트리


1. 이미지 빌드
--------------

~~~~ bash
REGISTRY=registry.corp.example/aprism \
BACKEND_BASE_URL=https://api.aprism.acme.example \
APRISM_DIR=../aprism \
./build-images.sh
~~~~

끝나면 values에 넣을 `image.registry` / `image.tag`를 출력합니다.

 -  콘솔은 `BACKEND_BASE_URL`(= `https://<api 호스트>`)이 번들에 들어가므로
    사이트마다 빌드합니다. `CONSOLE_ENVIRONMENT`는 콘솔이 아는 값이어야
    합니다 (`frontend/apps/app.aprism.io/.config/parse-env.ts`, 기본
    `production`). 같은 커밋으로 여러 사이트 콘솔을 한 레지스트리에 올리면
    태그가 겹치므로 `console.image.tag`를 따로 주세요.
 -  기본 플랫폼은 `linux/amd64`. ARM 클러스터면 `PLATFORM=linux/arm64`.
 -  Triton 이미지는 [aios-aprism-nl-identifier] README대로 빌드해
    `$REGISTRY/aios-aprism-identifier:<버전>`으로 올립니다.

[aios-aprism-nl-identifier]: https://github.com/theori-io/aios-aprism-nl-identifier


2. 사이트 values
----------------

`examples/site.yaml`을 `sites/<site>.yaml`로 복사해 채웁니다. 보통 바꾸는
것은 `image`, `domain`, `environment`, StorageClass, 메일, Triton 노드
배치입니다. 전체 항목은 `charts/aprism/values.yaml`에 있습니다.

### 시크릿

차트가 Secret `aprism`을 만듭니다. `secrets.*`를 비워 두면 처음 설치할 때
무작위로 만들고, 이후 업그레이드에서는 그대로 유지합니다. Secret은
`helm uninstall`에도 남습니다 (PostgreSQL 데이터가 그 비밀번호를 쓰므로).
값을 직접 넣으려면 `sites/<site>.secrets.yaml`(git-ignored)에 두고 `-f`로
함께 넘기거나, 미리 만든 Secret을 `secrets.existingSecret`으로 지정합니다.

### 인증서

~~~~ bash
# Ingress 인증서 (모든 호스트 포함)
kubectl -n aprism create secret tls aprism-tls --cert=tls.crt --key=tls.key
~~~~

MITM 중간 인증서(aprism-ops `onprem/certs/<site>/`)는 미리 만든 Secret을
`mitmCA.existingSecret`으로 지정하거나, 설치할 때 파일로 넘깁니다:
`--set-file mitmCA.cert=intermediate.pem --set-file mitmCA.key=intermediate.key`.


3. 설치와 업그레이드
--------------------

~~~~ bash
kubectl create namespace aprism

helm install aprism charts/aprism -n aprism \
  -f sites/acme.yaml --timeout 20m
~~~~

첫 설치에서는 DB가 릴리스와 함께 생기므로 마이그레이션이 설치 **후**
(post-install hook) 돕니다. 그동안 서버들이 재시작될 수 있고, 끝나면
정상화됩니다. 첫 설치에는 `--wait`를 주지 마세요. `--wait`면 Helm이 서버가
준비되기를 기다린 뒤에 hook을 돌리는데, 서버는 마이그레이션이 끝나야
준비되므로 설치가 끝나지 않습니다.

업그레이드는 이미지 태그를 바꾸고:

~~~~ bash
helm upgrade aprism charts/aprism -n aprism -f sites/acme.yaml --timeout 20m
~~~~

마이그레이션이 새 서버보다 **먼저**(pre-upgrade hook) 돌고, 실패하면
업그레이드가 멈추고 기존 서버가 그대로 남습니다. 로그는
`kubectl -n aprism logs job/aprism-migrate`. 모듈 롤아웃처럼 순서가 따로
있는 변경은 aprism `DEPLOYMENT.md`를 따릅니다.

배포 전에 결과를 보려면 `helm template aprism charts/aprism -n aprism -f sites/acme.yaml`.


참고
----

 -  **첨부파일 링크에는 인증이 없습니다.** 온프렘 번들과 같은 방식이라
    `attachments` 호스트는 고객사 내부망에서만 열어 두세요.
 -  외부 DB(`postgresql.enabled: false`, `db.host`)는 TLS를 켜야 하고
    (agent-server 계열이 `sslmode=require`), pg_cron의
    `cron.database_name`이 `db.name`이어야 하며, 마이그레이션이
    `CREATE EXTENSION pg_cron`을 하므로 superuser가 필요합니다.
 -  Datadog 에이전트는 없고 추적은 꺼 두었습니다.
 -  `charts/aprism/files/rootca/`는 aprism `agent-server/rootca/`의
    사본입니다 (agent-server의 전역 신뢰 CA). 추가는
    `agentServer.extraTrustedCAs`, 고객사 미들박스 CA는 콘솔의 Trusted CAs가
    낫습니다.
 -  Risk Detector는 `inferenceApi.extraEnv`, classifier는
    `apiServer.classifierApiUrl`로 켭니다. aprism `DEPLOYMENT.md`의 롤아웃
    순서를 따르세요.
