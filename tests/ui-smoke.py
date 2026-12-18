"""Offline Playwright smoke check: intercepts every remote API call."""
from pathlib import Path
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from functools import partial
from threading import Thread
import json
from playwright.sync_api import sync_playwright, expect

root = Path(__file__).resolve().parents[1]
server = ThreadingHTTPServer(("127.0.0.1", 0), partial(SimpleHTTPRequestHandler, directory=str(root)))
Thread(target=server.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{server.server_port}/"
out = root / "ui-screenshots"
out.mkdir(exist_ok=True)
user = {"id": "test-interface", "email": "test@example.invalid"}
cloud = {}
errors = []

def mock(route):
    address = route.request.url
    if not address.startswith("https://chatgptr-api.onrender.com/"):
        route.abort()
        return
    response = {}
    if address.endswith("/auth/login"):
        response = {"user":user, "access_token":"synthetic-token", "refresh_token":"synthetic-refresh", "expires_at":9999999999}
    elif address.endswith("/auth/user"):
        response = user
    elif address.endswith("/subscription"):
        response = {"plan":"free"}
    elif address.endswith("/sync"):
        data = route.request.post_data_json or {}
        if data.get("action") == "write":
            cloud.clear()
            cloud.update(data.get("data") or {})
        response = {"data":cloud,"revision":1}
    elif address.endswith("/chat"):
        response = {"reply":"Тестовый ответ интерфейса.\n\n**Готово!**"}
    route.fulfill(status=200, headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"*","Access-Control-Allow-Methods":"*"}, content_type="application/json", body=json.dumps(response))

try:
    with sync_playwright() as p:
        browser = p.chromium.launch()
        context = browser.new_context(viewport={"width":1366,"height":768}, reduced_motion="reduce")
        context.route("https://**", mock)
        page = context.new_page()
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.add_init_script("localStorage.setItem('cg_whats_new_test-interface','9999-12-31-99')")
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
        page.get_by_text("Калькулятор",exact=True).first.click()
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
