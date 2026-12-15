"""Serve the Flutter preview and its fixed Hongguo development proxy."""

import argparse
import json
import re
import urllib.error
import urllib.parse
import urllib.request
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

SITE = 'https://hongguoduanju.com'
UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36'
MAX_BYTES = 8 * 1024 * 1024


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, response, code, message, headers, url):
        raise urllib.error.HTTPError(url, code, 'Upstream redirect refused', headers, response)


class PreviewHandler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path.startswith('/_hongguo/') or self.path.startswith('/_cover?'):
            self.proxy()
        else:
            super().do_GET()

    def do_POST(self):
        self.proxy()

    def proxy(self):
        parsed = urllib.parse.urlsplit(self.path)
        upstream = None
        if parsed.path.startswith('/_hongguo/'):
            path = parsed.path[len('/_hongguo'):]
            allowed = re.fullmatch(r'/category/(?:real-drama|comic-drama|ai-drama)(?:/[a-z0-9-]+)?|/detail|/player/[0-9]+(?:/[A-Za-z0-9_-]+)?|/api/search/result|/api/video/protected/fallback-play-info', path)
            if allowed:
                upstream = SITE + path + ('?' + parsed.query if parsed.query else '')
        elif parsed.path == '/_cover' and self.command == 'GET':
            target = urllib.parse.parse_qs(parsed.query).get('url', [''])[0]
            image = urllib.parse.urlsplit(target)
            if image.scheme == 'https' and re.fullmatch(r'p[0-9]+-novel\.byteimg\.com', image.netloc) and image.path.startswith('/novel-pic/'):
                upstream = target
        if upstream is None or len(upstream) > 4096:
            self.send_error(400, 'Unsupported preview source')
            return
        body = None
        if self.command == 'POST':
            if parsed.path != '/_hongguo/api/video/protected/fallback-play-info':
                self.send_error(405)
                return
            size = int(self.headers.get('Content-Length', '0'))
            if size <= 0 or size > 4096:
                self.send_error(413)
                return
            body = self.rfile.read(size)
        request = urllib.request.Request(upstream, data=body, headers={
            'User-Agent': UA, 'Referer': SITE + '/',
            'Accept': '*/*', 'Accept-Encoding': 'identity',
            **({'Content-Type': 'application/json'} if body else {}),
        })
        try:
            opener = urllib.request.build_opener(NoRedirect())
            with opener.open(request, timeout=18) as response:
                payload = response.read(MAX_BYTES + 1)
                if len(payload) > MAX_BYTES:
                    self.send_error(502, 'Upstream response too large')
                    return
                self.send_response(response.status)
                self.send_header('Content-Type', response.headers.get('Content-Type', 'application/octet-stream'))
                self.send_header('Content-Length', str(len(payload)))
                self.send_header('Cache-Control', 'no-store')
                self.end_headers()
                self.wfile.write(payload)
        except urllib.error.HTTPError as error:
            self.send_error(error.code, 'Source request rejected')
        except (OSError, ValueError):
            payload = json.dumps({'error': 'Source connection unavailable'}).encode()
            self.send_response(502)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--port', type=int, default=8767)
    parser.add_argument('--directory', default='build/web')
    args = parser.parse_args()
    server = ThreadingHTTPServer(('127.0.0.1', args.port), partial(PreviewHandler, directory=args.directory))
    print(f'Reelo preview http://127.0.0.1:{args.port}', flush=True)
    server.serve_forever()
