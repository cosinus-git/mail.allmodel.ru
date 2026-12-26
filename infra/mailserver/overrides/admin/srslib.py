# Patched srslib.generate_hash: use URL-safe base64 alphabet (-_) instead of (+/)
# to avoid "Bad address mailbox syntax" from strict MTAs (e.g. Yandex) when SRS
# addresses are used as envelope sender. Backward-compatible: check_hash accepts
# both urlsafe and standard base64 hashes so existing SRS bounces still reverse.
import base64, hmac, hashlib, re, string, time, datetime
from typing import List, Tuple, Union


class Error(Exception):
  """Base class for SRS errors."""


class InvalidAddressError(Error, ValueError):
  """Invalid email address."""


class InvalidHashError(Error):
  """Invalid hash in an SRS address."""


class InvalidTimestampError(Error):
  """Invalid timestamp in an SRS address."""


class SRS(object):
  _SRS0_OPAQUE = re.compile(r"""
      SRS0
      ([-+=].+)
      """, re.IGNORECASE | re.VERBOSE)
  _SRS0 = re.compile(r"""
      SRS0
      [-+=]
      ([^=]+)
      =
      ([^=]+)
      =
      ([^=]+)
      =
      (.+)
  """, re.IGNORECASE | re.VERBOSE)
  _SRS1 = re.compile(r"""
      SRS1
      [-+=]
      ([^=]+)
      =
      ([^=]+)
      =
      ([-+=].+)
      """, re.IGNORECASE | re.VERBOSE)
  _TS_ALPHABET = string.ascii_uppercase + '234567'
  _TS_REVERSE = {}
  _SECONDS_IN_DAY = datetime.timedelta(days=1).total_seconds()

  def __init__(self, secret, prev_secrets=[], validity_days=21, hash_length=4):
    self._TS_REVERSE = {self._TS_ALPHABET[i]: i for i in range(len(self._TS_ALPHABET))}
    self._secret = self._to_bytes(secret)
    self._prev_secrets = [self._to_bytes(secret) for secret in prev_secrets]
    self._validity_days = validity_days
    self._hash_length = hash_length
    self._valid_ts_cache = None
    self._time_fn = time.time

  def forward(self, from_addr, alias_host):
    from_local_part, from_host = self._split_addr(from_addr)

    m = self._SRS1.match(from_local_part)
    if m:
      try:
        self.check_hash(m.group(1), m.group(2) + m.group(3), from_addr)
      except InvalidHashError:
        pass
      else:
        first_host = m.group(2)
        opaque = m.group(3)
        return 'SRS1%s%s=%s=%s@%s' % (
            from_local_part[4],
            self.generate_hash(first_host + opaque, self._secret, self._hash_length),
            first_host,
            opaque,
            alias_host)

    m = self._SRS0.match(from_local_part)
    if m:
      try:
        self.check_hash(m.group(1), m.group(2) + m.group(3) + m.group(4), from_addr)
      except InvalidHashError:
        pass
      else:
        return 'SRS1%s%s=%s=%s@%s' % (
            from_local_part[4],
            self.generate_hash(from_host + from_local_part, self._secret, self._hash_length),
            from_host,
            from_local_part,
            alias_host)

    ts = self.generate_ts()
    return 'SRS0=%s=%s=%s=%s@%s' % (
        self.generate_hash(ts + from_host + from_local_part, self._secret, self._hash_length),
        ts,
        from_host,
        from_local_part,
        alias_host)

  def reverse(self, srs_addr):
    srs_local_part, _ = self._split_addr(srs_addr)

    m = self._SRS0.match(srs_local_part)
    if m:
      self.check_hash(m.group(1), m.group(2) + m.group(3) + m.group(4), srs_addr)
      self.check_ts(m.group(2), srs_addr)
      return '%s@%s' % (m.group(4), m.group(3))

    m = self._SRS1.match(srs_local_part)
    if m:
      self.check_hash(m.group(1), m.group(2) + m.group(3), srs_addr)
      local_host = m.group(2)
      opaque_local = m.group(3)
      m_opaque = self._SRS0_OPAQUE.match(opaque_local)
      if not m_opaque:
        raise InvalidAddressError('Invalid SRS1 opaque part: "%s"' % opaque_local)
      return '%s@%s' % (opaque_local, local_host)

    raise InvalidAddressError(
        'Not an SRS address: local_part "%s" does not match SRS0 or SRS1 pattern' % srs_local_part)

  @classmethod
  def is_srs_address(cls, addr):
    local_part, _ = cls._split_addr(addr)
    return bool(local_part.upper().startswith('SRS0') or local_part.upper().startswith('SRS1'))

  @classmethod
  def _split_addr(cls, addr):
    try:
      local_part, host = addr.split('@')
    except ValueError:
      raise InvalidAddressError('Invalid from_addr address: "%s"' % addr)
    else:
      return (local_part, host)

  def _hash_raw(self, s, secret, hash_length):
    return base64.b64encode(
        hmac.new(secret, s.lower().encode('utf-8'), hashlib.sha1).digest())[:hash_length].decode('utf-8')

  def generate_hash(self, s, secret, hash_length):
    # URL-safe: replace +/ with -_ so the hash is safe in SMTP envelope local-parts.
    return self._hash_raw(s, secret, hash_length).replace('+', '-').replace('/', '_')

  def check_hash(self, h, s, addr):
    # Accept both urlsafe (new) and standard base64 (legacy) hashes for compatibility.
    secrets = [self._secret] + self._prev_secrets
    h_low = h.lower()
    for secret in secrets:
      safe = self._hash_raw(s, secret, len(h)).replace('+', '-').replace('/', '_').lower()
      legacy = self._hash_raw(s, secret, len(h)).lower()
      if h_low == safe or h_low == legacy:
        return
    raise InvalidHashError('Invalid hash in SRS address: "%s"' % addr)

  def generate_ts(self, t=None):
    if t is None:
      t = self._time_fn()
    t_int = int(t / self._SECONDS_IN_DAY) % (1 << 10)
    t1 = int(t_int // (1 << 5))
    t2 = int(t_int % (1 << 5))
    return self._TS_ALPHABET[t1] + self._TS_ALPHABET[t2]

  def check_ts(self, ts, addr):
    if len(ts) != 2:
      raise InvalidTimestampError(
          'Invalid timestamp string (wrong size): "%s"' % ts)
    for c in ts.upper():
      if c not in self._TS_REVERSE:
        raise InvalidTimestampError(
            'Invalid character in timestamp: "%s"' % c)
    now = self._time_fn()
    now_int = int(now / self._SECONDS_IN_DAY)
    offsets = ([0] + list(range(1, self._validity_days + 1)) +
        list(range(-(1 << 9), -(1 << 9) + self._validity_days)))
    valid_timestamps = [(now_int + offset) % (1 << 10) for offset in offsets]
    ts_int = self._TS_REVERSE[ts[0].upper()] * (1 << 5) + self._TS_REVERSE[ts[1].upper()]
    if ts_int not in valid_timestamps:
      raise InvalidTimestampError(
          'Invalid timestamp %s in SRS address "%s"' % (ts, addr))

  @classmethod
  def _to_bytes(cls, secret):
    if type(secret) == str:
      return secret.encode('utf-8')
    else:
      return secret