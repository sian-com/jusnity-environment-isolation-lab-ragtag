"""教材用のブログ記事掲載用アプリ（架空。実在の製品・サービスを模したものではありません）。"""
import html
import os
from pathlib import Path

from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import HTMLResponse, PlainTextResponse

SERVICE_ID = "jusnity-env-isolation-lab"
THEME_DIR = Path(__file__).resolve().parent / "blog_themes"

app = FastAPI(title="Demo Store Blog", docs_url=None, redoc_url=None, openapi_url=None)

POSTS = [
    {"slug": "lab-new-arrivals", "title": "今週の入荷（架空）", "body": "サンプルのジャケットとスニーカーが入荷しました。"},
    {"slug": "lab-care-guide", "title": "お手入れガイド（架空）", "body": "ウール素材のお手入れ方法を紹介します。"},
]


@app.get("/blog/ready")
def ready():
    return {
        "status": "ok",
        "service": SERVICE_ID,
        "component": "blog",
        "variant": "vulnerable-main",
        "posts": len(POSTS),
    }


@app.get("/blog/", response_class=HTMLResponse)
def blog_index():
    items = "".join(
        f"<article><h2>{html.escape(p['title'])}</h2><p>{html.escape(p['body'])}</p></article>" for p in POSTS
    )
    body = (
        "<!doctype html><html lang='ja'><head><meta charset='utf-8'>"
        "<title>ショップブログ（デモ）</title>"
        "<link rel='stylesheet' href='/blog/theme?file=default.css'></head><body>"
        f"<h1>ショップブログ（デモ）</h1>{items}</body></html>"
    )
    return HTMLResponse(content=body)


@app.get("/blog/theme")
def blog_theme(file: str = Query(...)):
    # 教材用に置いた脆弱性（実際の事案で悪用された脆弱性の種類は公表されていません）：
    # 指定されたテーマファイル名を検査せずにディレクトリと結合して読むため、
    # "../" や絶対パスを渡すと、このアプリが動いている環境の任意のファイルが読めてしまう。
    path = os.path.join(str(THEME_DIR), file)
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            data = fh.read()
    except (FileNotFoundError, IsADirectoryError, NotADirectoryError):
        raise HTTPException(status_code=404, detail="theme_not_found")
    return PlainTextResponse(content=data, media_type="text/css")
