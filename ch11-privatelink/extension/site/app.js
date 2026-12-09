// app.js — 11장 확장 실습용 최소 SPA (인가 코드 + PKCE, 토큰은 메모리에만 보관)
(function () {
  const $ = (id) => document.getElementById(id);
  const cfg = window.APP_CONFIG;
  let tokens = null; // { access_token, id_token } — 메모리에만 둔다

  if (!cfg) {
    $("status").textContent = "config.js가 없다. 18절에서 Cognito 값을 넣은 config.js를 올린다.";
    $("btn-login").disabled = true;
  }

  // ---------- 도우미 ----------
  const b64url = (bytes) =>
    btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const randomString = () => b64url(crypto.getRandomValues(new Uint8Array(32)));
  const sha256 = (text) => crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  // 서명 검증 없이 내용만 풀어 본다(화면 표시용). 검증은 ALB와 백엔드가 한다.
  const decode = (jwt) => JSON.parse(atob(jwt.split(".")[1].replace(/-/g, "+").replace(/_/g, "/")));

  // ---------- 로그인: Cognito 로그인 화면으로 이동 ----------
  async function login() {
    const verifier = randomString();
    const state = randomString();
    sessionStorage.setItem("pkce_verifier", verifier); // 로그인 왕복 동안만 보관
    sessionStorage.setItem("oauth_state", state);
    const params = new URLSearchParams({
      response_type: "code",
      client_id: cfg.clientId,
      redirect_uri: cfg.redirectUri,
      scope: "openid email",
      state: state,
      code_challenge: b64url(await sha256(verifier)),
      code_challenge_method: "S256",
    });
    location.href = `${cfg.cognitoDomain}/oauth2/authorize?${params}`;
  }

  // ---------- 콜백: 인가 코드를 토큰으로 교환 ----------
  async function handleCallback() {
    const q = new URLSearchParams(location.search);
    const code = q.get("code");
    if (!code) return;
    history.replaceState(null, "", location.pathname); // 주소창에서 code 제거
    const verifier = sessionStorage.getItem("pkce_verifier");
    const savedState = sessionStorage.getItem("oauth_state");
    sessionStorage.removeItem("pkce_verifier");
    sessionStorage.removeItem("oauth_state");
    if (!verifier || q.get("state") !== savedState) {
      $("status").textContent = "state가 맞지 않는다. 다시 로그인한다.";
      return;
    }
    const res = await fetch(`${cfg.cognitoDomain}/oauth2/token`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        grant_type: "authorization_code",
        client_id: cfg.clientId,
        code: code,
        redirect_uri: cfg.redirectUri,
        code_verifier: verifier,
      }),
    });
    if (!res.ok) {
      $("status").textContent = `토큰 교환 실패: HTTP ${res.status}`;
      return;
    }
    tokens = await res.json();
  }

  function logout() {
    tokens = null;
    const params = new URLSearchParams({ client_id: cfg.clientId, logout_uri: cfg.redirectUri });
    location.href = `${cfg.cognitoDomain}/logout?${params}`;
  }

  // ---------- API 호출 ----------
  async function callApi(kind) {
    const headers = {};
    if (kind !== "none") {
      if (!tokens) {
        $("result").textContent = "먼저 로그인한다.";
        return;
      }
      headers["Authorization"] = "Bearer " + (kind === "id" ? tokens.id_token : tokens.access_token);
    }
    const res = await fetch("/api/orders", { headers: headers, cache: "no-store" });
    const body = await res.text();
    $("result").textContent = `HTTP ${res.status}\n\n${body.slice(0, 600)}`;
  }

  // ---------- 화면 ----------
  function render() {
    if (!cfg) return;
    $("guest").hidden = !!tokens;
    $("member").hidden = !tokens;
    if (!tokens) {
      $("status").textContent = "로그인하지 않았다. 페이지는 공개이고, API는 토큰이 있어야 통과한다.";
      return;
    }
    const at = decode(tokens.access_token);
    const it = decode(tokens.id_token);
    $("status").textContent = "로그인했다.";
    $("email").textContent = it.email || it["cognito:username"];
    $("claims").textContent = JSON.stringify(
      { iss: at.iss, client_id: at.client_id, token_use: at.token_use, scope: at.scope,
        exp: new Date(at.exp * 1000).toLocaleString() }, null, 2);
  }

  $("btn-login").onclick = login;
  $("btn-logout").onclick = logout;
  $("btn-api-access").onclick = () => callApi("access");
  $("btn-api-id").onclick = () => callApi("id");
  $("btn-api-none").onclick = () => callApi("none");
  $("btn-show-tokens").onclick = () => {
    $("tokens").hidden = false;
    $("tokens").textContent = `ACCESS_TOKEN=${tokens.access_token}\n\nID_TOKEN=${tokens.id_token}`;
  };

  if (cfg) handleCallback().then(render);
})();
