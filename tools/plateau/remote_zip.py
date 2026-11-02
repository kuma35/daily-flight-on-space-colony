"""Read a remote zip with HTTP Range requests (no full download).

JP: 配布 ZIP(数百 MB〜数 GB)を全部取らずに、目次の表示と、中の 1 ファイルの
ストリーム読み出しをするための部品。サーバーが Range に対応している必要がある
(G空間情報センターの PLATEAU 配布は対応を確認済み、2026-11-02)。
対応していないサーバー(Range を無視して 200 で全体を返す)は、黙って壊れた
データを読まないよう、例外で止める。

使い方(目次。2 つ目の引数は、ファイル名に含まれる文字列での絞り込み):
    python3 -I tools/plateau/remote_zip.py <zip の URL> [絞り込み文字列]
"""
import io
import sys
import time
import urllib.error
import urllib.request
import zipfile

TIMEOUT_S = 60
RETRIES = 3
RETRY_WAIT_S = 2.0


class RangeNotSupported(RuntimeError):
    """The server did not honour an HTTP Range request.

    JP: サーバーが Range 指定に従わなかった。
    """


def _open(req):
    """Open a request with a timeout and a few retries.

    JP: 一時的な失敗(接続切れ・タイムアウト・5xx)は数回やり直す。4xx はやり直さない。
    """
    last = None
    for i in range(RETRIES):
        try:
            return urllib.request.urlopen(req, timeout=TIMEOUT_S)
        except urllib.error.HTTPError as e:
            if e.code < 500:
                raise
            last = e
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            last = e
        time.sleep(RETRY_WAIT_S * (i + 1))
    raise last


class RangeFile(io.RawIOBase):
    """Seekable read-only file object backed by HTTP Range requests.

    JP: 読むたびに Range リクエストを 1 回送る。`io.BufferedReader` で包んで使う
    (小さい読み出しのたびに通信しないため)。
    """

    def __init__(self, url):
        self.url = url
        head = _open(urllib.request.Request(url, method="HEAD")).headers
        length = head.get("Content-Length")
        if length is None:
            raise RangeNotSupported("Content-Length が無い: " + url)
        self.size = int(length)
        self.pos = 0

    def seekable(self):
        return True

    def readable(self):
        return True

    def tell(self):
        return self.pos

    def seek(self, off, whence=0):
        if whence == 0:
            self.pos = off
        elif whence == 1:
            self.pos += off
        else:
            self.pos = self.size + off
        return self.pos

    def read(self, n=-1):
        if n < 0 or self.pos + n > self.size:
            n = self.size - self.pos
        if n <= 0:
            return b""
        end = self.pos + n - 1
        req = urllib.request.Request(
            self.url, headers={"Range": f"bytes={self.pos}-{end}"})
        r = _open(req)
        # 206 以外(200 で全体を返すなど)は、先頭からのデータを pos からのものとして
        # 読んでしまい、黙って壊れるので止める。
        if r.status != 206:
            raise RangeNotSupported(f"Range に 206 以外の応答 ({r.status}): {self.url}")
        data = r.read()
        if len(data) != n:
            raise RangeNotSupported(
                f"Range の長さが違う (要求 {n}, 受信 {len(data)}): {self.url}")
        self.pos += len(data)
        return data

    def readinto(self, b):
        d = self.read(len(b))
        b[:len(d)] = d
        return len(d)


def open_zip(url, buffer_mb=8):
    """Open a remote zip as a ZipFile.

    JP: URL の ZIP を、全部は取らずに ZipFile として開く。
    """
    f = io.BufferedReader(RangeFile(url), buffer_size=buffer_mb * 1024 * 1024)
    return zipfile.ZipFile(f)


def main():
    z = open_zip(sys.argv[1])
    key = sys.argv[2] if len(sys.argv) > 2 else None
    print(len(z.infolist()), "entries")
    for i in z.infolist():
        if key and key not in i.filename:
            continue
        print(f"{i.file_size / 1048576:9.2f} MB "
              f"(zip {i.compress_size / 1048576:8.2f}) {i.filename}")


if __name__ == "__main__":
    main()
