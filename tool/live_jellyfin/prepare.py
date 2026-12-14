"""Provision a fresh, localhost-only Jellyfin instance with a synthetic movie."""
import argparse
import json
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urlsplit
from urllib.request import ProxyHandler, Request, build_opener


USER = "Cinema CI"
CLIENT = 'MediaBrowser Client="Cinema CI setup", Device="CI", DeviceId="ci-bootstrap", Version="1"'
OPEN = build_opener(ProxyHandler({})).open


def request(base, path, *, post=False, body=None, token=None):
    data = json.dumps(body).encode() if body is not None else (b"" if post else None)
    headers = {"Accept": 'application/json; profile="PascalCase", application/json;q=0.9',
               "Authorization": CLIENT + (f', Token="{token}"' if token else "")}
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = Request(base + "/" + path, data=data, headers=headers)
    with OPEN(req, timeout=5) as response:
        payload = response.read()
        return json.loads(payload) if payload else None


def wait_for(action, description):
    deadline = time.monotonic() + 100
    last_error = None
    while time.monotonic() < deadline:
        try:
            result = action()
            if result:
                return result
        except HTTPError as error:
            if error.code not in {502, 503, 504}:
                raise
            last_error = error
        except URLError as error:
            last_error = error
        time.sleep(2)
    raise RuntimeError(f"Timed out waiting for {description}: {last_error}")


def prepare(base, media, password):
    if not password or len(password) < 16:
        raise ValueError("A generated CI-only password is required")
    info = wait_for(lambda: request(base, "System/Info/Public"), "Jellyfin startup")
    if info.get("StartupWizardCompleted", info.get("startupWizardCompleted")) is not False:
        raise ValueError(f"Expected a fresh test server, got info keys: {sorted(info)}")
    wait_for(lambda: request(base, "Startup/User"), "startup user endpoint")
    request(base, "Startup/User", post=True, body={"Name": USER, "Password": password})
    # Add the library before completing the wizard. Otherwise the server's
    # startup scan can race with the request to scan the newly created library.
    query = urlencode({"name": "Cinema CI", "collectionType": "movies",
                       "paths": media, "refreshLibrary": "false"})
    request(base, "Library/VirtualFolders?" + query, post=True,
            body={"LibraryOptions": {"EnableInternetProviders": False,
                                     "EnableRealtimeMonitor": False}})
    request(base, "Startup/Complete", post=True)
    identity = request(base, "Users/AuthenticateByName", post=True,
                       body={"Username": USER, "Pw": password})
    token, user_id = identity["AccessToken"], identity["User"]["Id"]
    request(base, "Library/Refresh", post=True, token=token)
    items = urlencode({"UserId": user_id, "Recursive": "true",
                       "IncludeItemTypes": "Movie", "Fields": "MediaSources"})
    def movie_ready():
        result = request(base, "Items?" + items, token=token)
        rows = result.get("Items", result.get("items", []))
        return [item for item in rows
                if (item.get("RunTimeTicks", item.get("runTimeTicks")) or 0) >= 3_500_000_000]

    wait_for(movie_ready, "synthetic movie metadata and runtime")
    print(f"Jellyfin {info.get('Version', info.get('version'))} is ready with a generated local movie.")


if __name__ == "__main__":
    import os
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", required=True)
    parser.add_argument("--media", required=True)
    args = parser.parse_args()
    url = urlsplit(args.url)
    if (url.scheme != "http" or url.hostname != "127.0.0.1" or not url.port
            or url.username or url.password or url.path or url.query or url.fragment):
        parser.error("Use a fresh server at http://127.0.0.1:PORT")
    prepare(args.url, args.media, os.environ.get("CINEMA_TEST_PASSWORD", ""))
