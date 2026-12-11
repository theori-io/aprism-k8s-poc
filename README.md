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
| `identifier-basic` | `aios-aprism-identifier-basic` (`identifierBasic`) | 8080 | GPU 없는 사이트용, 기본 꺼짐 |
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

 -  Helm 3, ingress-nginx. 다른 컨트롤러면 `ingress.className`과
    `ingress.annotations` / `ingress.agentAnnotations`를 바꿉니다. k3s 기본
    Traefik은 `sites/lima.yaml`처럼 `className: traefik`, 두 annotations는
    `{}`.
 -  RWX StorageClass (첨부파일: agent-server, api-server, inference-api,
    attachments가 함께 씀), RWO StorageClass (PostgreSQL). 노드가 하나면
    `attachmentsVolume.accessModes: [ReadWriteOnce]`로 RWO도 됩니다.
 -  GPU 노드와 NVIDIA device plugin (Triton). GPU가 없으면 아래
    [GPU 없는 사이트](#gpu-없는-사이트)
 -  이미지를 받을 레지스트리

### GPU 없는 사이트

`triton.enabled: false`, `identifierBasic.enabled: true`. identifier-basic은
nl-identifier의 정규식 부분만 CPU에서 돌리는 서버로
(aios-aprism-nl-identifier `deploy_identifier_basic`), Triton과 같은 HTTP
계약이라 inference-api는 그대로입니다. 모델이 없으므로 이름(NAME)과
조직명(ORGANIZATION)은 탐지하지 않습니다.

inference-api는 Triton 클라이언트 빌드(`sagemaker=false`)라 binary tensor로
보냅니다. identifier-basic은 [aios-aprism-nl-identifier#82][basic-binary] 이후 빌드여야
받습니다 (그 전 `v1.0.0.0`은 JSON만 받아 첫 탐지부터 400).

[basic-binary]: https://github.com/theori-io/aios-aprism-nl-identifier/pull/82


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

기존 값을 유지하는 것은 Helm `lookup`이라, 클러스터에 붙어 렌더링하는
`helm install` / `helm upgrade`에서만 됩니다. `helm template`으로 렌더링하는
ArgoCD·Flux 같은 GitOps 배포는 매번 새 값을 만들고, DB 비밀번호가 바뀌어
서버가 PostgreSQL에 붙지 못합니다. 그런 사이트는 `secrets.existingSecret`을
쓰세요.

Secret은 etcd에 평문으로 남습니다. k3s면 `--secrets-encryption`을
권합니다.

### 인증서

~~~~ bash
# Ingress 인증서 (모든 호스트 포함)
kubectl -n aprism create secret tls aprism-tls --cert=tls.crt --key=tls.key
~~~~

MITM 중간 인증서(aprism-ops `onprem/certs/<site>/`)는 미리 만든 Secret을
`mitmCA.existingSecret`으로 지정하거나, 설치할 때 파일로 넘깁니다:
`--set-file mitmCA.cert=intermediate.pem --set-file mitmCA.key=intermediate.key`.

agent-server가 upstream(LLM 서비스)을 검증하는 신뢰 CA는 이미지의 시스템
루트에 `charts/aprism/files/rootca/`를 더한 것입니다. 이 디렉터리에는
aprism `agent-server/rootca/` 중 공인 루트·중간 인증서만 있습니다. 고객사
망에 TLS를 다시 서명하는 장비(Zscaler, 사내 프록시 등)가 있으면 그 CA를
사이트에서 더합니다:

~~~~ bash
--set-file agentServer.extraTrustedCAs.corp-proxy=corp-proxy-root.pem
~~~~

각각 `<이름>.pem`으로 들어가고 PEM이어야 합니다 (DER `.cer`는
`openssl x509 -inform der -in x.cer -out x.pem`). 한 조직에만 필요하면
콘솔의 Trusted CAs가 낫습니다. aprism의 `agent-server/rootca/`에 고객사 CA를
더하는 방식은 그 CA를 모든 사이트가 신뢰하게 되므로 이 차트는 따르지
않습니다.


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


4. 조직과 관리자
----------------

api-server의 CLI로 만듭니다. `deploy/entrypoint.sh`가 `DB_*`로
`DATABASE_URL`을 만들어 주므로 그것을 거쳐 실행합니다:

~~~~ bash
cli() { kubectl -n aprism exec deploy/api-server -- deploy/entrypoint.sh .venv/bin/python "cli/$1" "${@:2}"; }

cli create_organization.py "Acme"
cli add_admin_user.py <organization id> admin@acme.example
cli issue_temp_password.py admin@acme.example   # 비밀번호 로그인일 때
~~~~

 -  로그인 방식은 api-server `LOGIN_METHODS`(기본 `["email"]`, 메일 코드)와
    조직의 `allowed_login_methods`가 모두 허락해야 합니다. 메일 서버가 없으면
    `apiServer.extraEnv`로 `LOGIN_METHODS='["email", "password"]'`를 주고
    조직에도 `password`를 허락하세요.
 -  `.localhost` 같은 예약 도메인 이메일은 거부됩니다.
 -  마이그레이션은 **그때 있던** 조직에만 Identifier 모듈을 켭니다. 설치 후
    만든 조직은 따로 켜야 합니다.


참고
----

 -  **첨부파일 링크에는 인증이 없습니다.** 온프렘 번들과 같은 방식이라
    `attachments` 호스트는 고객사 내부망에서만 열어 두세요.
 -  외부 DB(`postgresql.enabled: false`, `db.host`)는 TLS를 켜야 하고
    (agent-server 계열이 `sslmode=require`), pg_cron의
    `cron.database_name`이 `db.name`이어야 하며, 마이그레이션이
    `CREATE EXTENSION pg_cron`을 하므로 superuser가 필요합니다.
 -  Datadog 에이전트는 없고 추적은 꺼 두었습니다.

 -  Risk Detector는 `inferenceApi.extraEnv`, classifier는
    `apiServer.classifierApiUrl`로 켭니다. aprism `DEPLOYMENT.md`의 롤아웃
    순서를 따르세요.
 -  inference-api의 `/health`는 NER 백엔드 확인을 기다려 느릴 수 있어
    readiness에만 쓰고, liveness는 TCP입니다.
 -  런타임에 AWS를 쓰지 않습니다. 첨부파일은 PVC(`FILES_BACKEND=local`),
    MITM 서명은 파일 키, NER은 Triton입니다.


로컬 확인 (lima)
----------------

`sites/lima.yaml`은 Mac의 lima NixOS VM(aarch64) 안 k3s용입니다. 이미지는
ECR `*-prod`(arm64 포함)를 쓰고, ECR에 없는 것은 Mac에서 빌드해 노드에
넣습니다:

~~~~ bash
docker save <image> | limactl shell nixos sudo k3s ctr -n k8s.io images import -
~~~~

 -  `local/aprism/aprism-inference-api:mac`: ECR 것은 SageMaker 빌드라
    `build-images.sh inference-api`로 (`PLATFORM=linux/arm64 PUSH=0`).
 -  `local/aprism/aprism-postgresql:mac`: ECR에 없음 (`build-images.sh postgresql`).
 -  `aios-aprism-identifier-basic-dev:v1.0.0.0-arm64-bin`: ECR `v1.0.0.0`은
    amd64 전용이고 binary tensor를 못 받아 [#82][basic-binary] 브랜치로 빌드.

kubeconfig는 VM의 `/etc/rancher/k3s/k3s.yaml`입니다 (lima가 6443을
넘겨줌). lima는 Traefik의 svclb 포트를 넘겨주지 않으므로 port-forward로
엽니다:

~~~~ bash
export KUBECONFIG=~/.kube/config-lima
kubectl -n kube-system port-forward --address 0.0.0.0 svc/traefik 443:443
kubectl -n aprism port-forward svc/agent-server 18579:8579   # 클라이언트용
~~~~

 -  macOS는 root가 아니면 127.0.0.1의 443에 바인딩하지 못해 `0.0.0.0`입니다.
    같은 네트워크에 열리니 `sudo`로 `--address 127.0.0.1`을 쓰거나 잠깐만
    여세요.
 -  port-forward는 대상 Pod가 재시작되면 끊깁니다.
 -  `*.aprism.localhost`는 Chrome·curl이 알아서 127.0.0.1로 풉니다.
 -  `aprism-tls`는 Mac이 신뢰하지 않는 인증서라, 콘솔보다 먼저
    `https://api.aprism.localhost/docs`에서 경고를 수락해야 콘솔이 API를
    부릅니다.
 -  macOS 클라이언트는 aprism `scripts/config.<env>.json`(server
    `ws://localhost:18579/proxy`, 조직 ID, `certgen/root.pem`)으로
    `mise r switch-client-config <env>`. 프로파일은 시스템 설정 → 일반 →
    기기 관리에서 직접 설치해야 적용됩니다. `aprism-mitm-ca`는 그
    root의 `certgen/intermediate.pem` / `.key`로 만듭니다.
