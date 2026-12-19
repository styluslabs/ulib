#!/usr/bin/env python3
"""Upload an iOS .ipa to App Store Connect w/ the App Store Connect API build upload endpoints (no Xcode,
altool or Transporter needed); the uploaded build can then be added to TestFlight and/or an App Store version
on the App Store Connect website, same as an Xcode upload w/ the "App Store Connect" distribution option.

Only needs python3 and the openssl CLI (signs the ES256 JWT).  Usage:
  asc_upload.py --key AuthKey_XXX.p8 --key-id XXX --issuer-id <uuid> app.ipa   # upload, wait for processing
  asc_upload.py --key ... --key-id ... --issuer-id ... --check app.ipa         # auth + app lookup only

Ref: App Store Connect API 4.6.1 OpenAPI spec (buildUploads, buildUploadFiles)
"""

import argparse, base64, hashlib, json, os, plistlib, subprocess, sys, time, urllib.error, urllib.parse
import urllib.request, zipfile

API = "https://api.appstoreconnect.apple.com"


def b64url(b):
  return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw_sig(der, n=32):
  """ECDSA signature: openssl gives DER SEQUENCE { INTEGER r, INTEGER s }, JWT wants r || s (32 bytes each)"""
  def read_tlv(buf, i):
    tag, length = buf[i], buf[i+1]
    i += 2
    if length & 0x80:
      nbytes = length & 0x7f
      length = int.from_bytes(buf[i:i+nbytes], "big")
      i += nbytes
    return tag, buf[i:i+length], i + length
  tag, seq, _ = read_tlv(der, 0)
  assert tag == 0x30, "bad ECDSA signature"
  _, r, i = read_tlv(seq, 0)
  _, s, _ = read_tlv(seq, i)
  return int.from_bytes(r, "big").to_bytes(n, "big") + int.from_bytes(s, "big").to_bytes(n, "big")


class Asc:
  def __init__(self, key, key_id, issuer_id):
    self.key, self.key_id, self.issuer_id = key, key_id, issuer_id
    self.token, self.token_exp = None, 0

  def jwt(self):
    # tokens may be valid for at most 20 minutes; regenerate well before expiry
    now = int(time.time())
    if self.token and now < self.token_exp - 120:
      return self.token
    header = {"alg": "ES256", "kid": self.key_id, "typ": "JWT"}
    payload = {"iss": self.issuer_id, "iat": now, "exp": now + 1080, "aud": "appstoreconnect-v1"}
    signing_input = (b64url(json.dumps(header).encode()) + "." + b64url(json.dumps(payload).encode())).encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", self.key], input=signing_input,
        capture_output=True, check=True).stdout
    self.token = signing_input.decode() + "." + b64url(der_to_raw_sig(der))
    self.token_exp = now + 1080
    return self.token

  def call(self, method, path, body=None):
    req = urllib.request.Request(API + path, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "Bearer " + self.jwt(), "Content-Type": "application/json"})
    try:
      with urllib.request.urlopen(req, timeout=60) as resp:
        data = resp.read()
        return json.loads(data) if data else None
    except urllib.error.HTTPError as e:
      sys.exit("%s %s failed: HTTP %d\n%s" % (method, path, e.code, e.read().decode(errors="replace")))


def ipa_info(ipa):
  with zipfile.ZipFile(ipa) as z:
    names = [n for n in z.namelist() if n.startswith("Payload/") and n.count("/") == 2 and n.endswith(".app/Info.plist")]
    if len(names) != 1:
      sys.exit("expected one Payload/*.app/Info.plist in %s, found %s" % (ipa, names))
    return plistlib.loads(z.read(names[0]))


def file_md5(path):
  h = hashlib.md5()
  with open(path, "rb") as f:
    for chunk in iter(lambda: f.read(1 << 20), b""):
      h.update(chunk)
  return h.hexdigest()


def print_state(upload):
  st = upload["attributes"].get("state") or {}
  print("state:", st.get("state"))
  for kind in ("errors", "warnings", "infos"):
    for d in st.get(kind) or []:
      print("  %s: %s %s" % (kind[:-1], d.get("code"), d.get("description")))
  return st.get("state")


def main():
  ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
  ap.add_argument("ipa")
  ap.add_argument("--key", default=os.environ.get("ASC_KEY"), help="API key .p8 file (env ASC_KEY)")
  ap.add_argument("--key-id", default=os.environ.get("ASC_KEY_ID"), help="API key ID (env ASC_KEY_ID)")
  ap.add_argument("--issuer-id", default=os.environ.get("ASC_ISSUER_ID"), help="issuer ID (env ASC_ISSUER_ID)")
  ap.add_argument("--check", action="store_true", help="only check auth and look up the app; no upload")
  ap.add_argument("--no-wait", action="store_true", help="don't wait for App Store Connect processing")
  ap.add_argument("--timeout", type=int, default=1800, help="max seconds to wait for processing")
  args = ap.parse_args()
  if not (args.key and args.key_id and args.issuer_id):
    sys.exit("--key, --key-id and --issuer-id (or ASC_KEY, ASC_KEY_ID, ASC_ISSUER_ID) are required")

  info = ipa_info(args.ipa)
  bundle_id, version, build = info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"]
  size = os.path.getsize(args.ipa)
  print("%s: %s version %s build %s, %d bytes" % (args.ipa, bundle_id, version, build, size))

  asc = Asc(args.key, args.key_id, args.issuer_id)
  apps = asc.call("GET", "/v1/apps?" + urllib.parse.urlencode({"filter[bundleId]": bundle_id, "fields[apps]": "bundleId,name"}))
  app = next((a for a in apps["data"] if a["attributes"]["bundleId"] == bundle_id), None)
  if not app:
    sys.exit("no App Store Connect app w/ bundle ID " + bundle_id)
  print("app: %s (id %s)" % (app["attributes"]["name"], app["id"]))
  if args.check:
    recent = asc.call("GET", "/v1/apps/%s/buildUploads?limit=5" % app["id"])
    for u in recent.get("data", []):
      a = u["attributes"]
      print("  recent upload: %s (%s) %s %s" % (a.get("cfBundleShortVersionString"), a.get("cfBundleVersion"),
          a.get("createdDate"), (a.get("state") or {}).get("state")))
    print("check OK - nothing uploaded")
    return

  upload = asc.call("POST", "/v1/buildUploads", {"data": {"type": "buildUploads",
      "attributes": {"cfBundleShortVersionString": version, "cfBundleVersion": build, "platform": "IOS"},
      "relationships": {"app": {"data": {"type": "apps", "id": app["id"]}}}}})["data"]
  print("build upload id", upload["id"])

  ufile = asc.call("POST", "/v1/buildUploadFiles", {"data": {"type": "buildUploadFiles",
      "attributes": {"assetType": "ASSET", "fileName": os.path.basename(args.ipa), "fileSize": size, "uti": "com.apple.ipa"},
      "relationships": {"buildUpload": {"data": {"type": "buildUploads", "id": upload["id"]}}}}})["data"]
  ops = ufile["attributes"].get("uploadOperations") or []
  print("uploading in %d part(s)" % len(ops))
  with open(args.ipa, "rb") as f:
    for op in ops:
      f.seek(op["offset"])
      chunk = f.read(op["length"])
      headers = {h["name"]: h["value"] for h in op.get("requestHeaders") or []}
      req = urllib.request.Request(op["url"], data=chunk, method=op["method"], headers=headers)
      for attempt in range(3):
        try:
          with urllib.request.urlopen(req, timeout=300) as resp:
            resp.read()
          break
        except (urllib.error.URLError, TimeoutError) as e:
          if attempt == 2:
            sys.exit("upload of part %s failed: %s" % (op.get("partNumber"), e))
          time.sleep(5)
      print("  part %s: %d bytes" % (op.get("partNumber"), len(chunk)))

  asc.call("PATCH", "/v1/buildUploadFiles/" + ufile["id"], {"data": {"type": "buildUploadFiles", "id": ufile["id"],
      "attributes": {"uploaded": True, "sourceFileChecksums": {"file": {"hash": file_md5(args.ipa), "algorithm": "MD5"}}}}})
  print("upload committed")
  if args.no_wait:
    return

  deadline = time.time() + args.timeout
  state = None
  while time.time() < deadline:
    upload = asc.call("GET", "/v1/buildUploads/" + upload["id"])["data"]
    state = print_state(upload)
    if state in ("COMPLETE", "FAILED"):
      break
    time.sleep(30)
  sys.exit(0 if state == "COMPLETE" else 1)


if __name__ == "__main__":
  main()
