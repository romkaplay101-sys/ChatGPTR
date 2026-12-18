"""Offline Playwright smoke check: intercepts every remote API call."""
from pathlib import Path
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from functools import partial
from threading import Thread
from playwright.sync_api import sync_playwright, expect

root = Path(__file__).resolve().parents[1]
server = ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(root)))
Thread(target=server.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{server.server_port}/"
out = root / "ui-screenshots"
out.mkdir(exist_ok=True)
user = {"id": "test-interface", "email": "test@example.invalid"}
errors = []
# Use an in-page network fixture to avoid cross-origin browser preflight
# behavior affecting the test. The shipped application is unmodified.
fixture = """
(() => {
  if(window.top !== window) return;
  const user = {id: 'test-interface', email: 'test@example.invalid'};
  let cloud = {};
  const nativeFetch = window.fetch.bind(window);
  window.fetch = async (input, options = {}) => {
    const url = new URL(typeof input === 'string' ? input : input.url, location.href);
    if (url.origin === location.origin) return nativeFetch(input, options);
    if (url.origin !== 'https://chatgptr-api.onrender.com') throw Error('Offline test');
    const path = url.pathname;
    let data = {};
    if (path === '/api/auth/login') {
      data = {user, access_token:'synthetic-token', refresh_token:'synthetic-refresh', expires_at:9999999999};
    } else if (path === '/api/auth/user') data = user;
    else if (path === '/api/subscription') data = {plan:'free'};
    else if (path === '/api/sync') {
      const request = JSON.parse(options.body || '{}');
      if(request.action === 'write') cloud = request.data || {};
      data = {data:cloud, revision:1};
    } else if (path === '/api/chat') data = {reply:'Тестовый ответ интерфейса.\\n\\n**Готово!**'};
    return new Response(JSON.stringify(data), {status:200, headers:{'Content-Type':'application/json'}});
  };
  localStorage.setItem('cg_whats_new_test-interface','9999-12-31-99');
})();
"""

try:
    with sync_playwright() as p:
        browser = p.chromium.launch()
        context = browser.new_context(viewport={"width":1366,"height":768}, reduced_motion="reduce")
        context.route("https://**", lambda route: route.abort())
        page = context.new_page()
        page.set_default_timeout(10000)
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.add_init_script(fixture)
        page.goto(url)
        expect(page.locator("#authSubmit")).to_be_enabled(timeout=10000)
        page.screenshot(path=str(out / "login.png"))
        page.locator("#authEmail").fill(user["email"])
        page.locator("#authPassword").fill("test-password")
        page.locator("#authPasswordToggle").click()
        expect(page.locator("#authPassword")).to_have_attribute("type","text")
        page.locator("#authPasswordToggle").click()
        page.locator("#authSubmit").click()
        expect(page.locator("#authGate")).to_be_hidden(timeout=10000)
        expect(page.locator("#welcome")).to_be_visible()
        expect(page.locator("#modeButton")).to_contain_text("Free",timeout=10000)
        page.screenshot(path=str(out / "desktop.png"))
        for width,height in [(390,844),(320,667)]:
            page.set_viewport_size({"width":width,"height":height})
            page.screenshot(path=str(out / f"mobile-{width}.png"))
        page.set_viewport_size({"width":1366,"height":768})

        page.locator("#modeButton").click()
        expect(page.locator("#modeMenu")).to_be_visible()
        expect(page.locator("#modeButton")).to_have_attribute("aria-expanded","true")
        page.locator("#modeMenu .mode-option").nth(1).click()
        expect(page.locator("#codexWelcome")).to_be_visible()
        page.locator("#navChat").click()
        expect(page.locator("#welcome")).to_be_visible()
        page.locator("#attachToggle").click()
        expect(page.locator("#attachToggle")).to_have_attribute("aria-expanded","true")
        page.keyboard.press("Escape")
        expect(page.locator("#attachToggle")).to_have_attribute("aria-expanded","false")
        page.locator(".sidebar-tools summary").click()
        expect(page.locator(".sidebar-tools")).to_have_attribute("open","")
        page.locator(".sidebar-tools .nav").filter(has_text="Калькулятор").click()
        expect(page.locator("#calcDialog")).to_be_visible()
        page.locator("#calcInput").fill("2+2")
        page.locator("#calcDialog button[type=submit]").click()
        expect(page.locator("#calcResult")).to_contain_text("4")
        page.keyboard.press("Escape")
        page.locator("#navProjects").click()
        expect(page.locator("#projectsDialog")).to_be_visible()
        page.keyboard.press("Escape")
        page.get_by_role("button",name="Сменить тему").click()
        expect(page.locator("html")).to_have_attribute("data-app-theme","light")
        expect(page.locator(".main")).to_have_css("background-color","rgb(248, 247, 251)")
        page.wait_for_timeout(200)
        page.screenshot(path=str(out / "light.png"))
        page.get_by_role("button",name="Сменить тему").click()
        page.locator("#prompt").fill("Привет")
        page.locator("#send").click()
        expect(page.locator("#chat")).to_be_visible()
        expect(page.locator(".message.assistant")).to_contain_text("Готово!",timeout=15000)
        expect(page.locator("#send")).to_be_enabled(timeout=15000)
        page.screenshot(path=str(out / "conversation.png"))
        page.locator(".new-chat").click()
        expect(page.locator("#welcome")).to_be_visible()

        for width,height in [(390,844),(320,667)]:
            page.set_viewport_size({"width":width,"height":height})
            expect(page.locator(".mobile-menu")).to_be_visible()
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), "Page overflows horizontally"
            expect(page.locator("#send")).to_be_in_viewport()
            page.screenshot(path=str(out / f"mobile-{width}.png"))
            page.locator(".mobile-menu").click()
            expect(page.locator("#sidebar")).to_have_class("sidebar open")
            expect(page.locator(".mobile-menu")).to_have_attribute("aria-expanded","true")
            page.keyboard.press("Escape")
            expect(page.locator(".mobile-menu")).to_have_attribute("aria-expanded","false")
        assert not errors, errors
        browser.close()
        print("PASS: mock login, password reveal, mode, attachment, calculator, projects, theme, chat and two mobile sizes")
finally:
    server.shutdown()
