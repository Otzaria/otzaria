"""A small evaluator of GitHub Actions expressions, enough to test workflow conditions by BEHAVIOUR.

Supports what the release workflow uses: string/number/bool/null literals, context lookups
(github.x, inputs.x, needs.job.result, needs.job.outputs.x, vars.x, env.x, matrix.x), `!`, `&&`, `||`,
`==`, `!=`, parentheses and the functions cancelled(), always(), success(), startsWith(), contains(),
format(). Semantics follow the documentation: `&&`/`||` return an operand (so `a && '' || b` is `b`),
comparison is case-insensitive for strings, falsy values are false, 0, '' and null.

Not a full implementation: an unsupported token raises, so a workflow that starts using something new
fails the test loudly instead of being evaluated wrongly."""
from __future__ import annotations

import math
import re

_TOKEN = re.compile(
    r"\s*(?:(?P<num>-?\d+(?:\.\d+)?)|(?P<str>'(?:[^']|'')*')|(?P<op>&&|\|\||==|!=|[!(),])|(?P<id>[A-Za-z_][\w.\-]*))"
)


class ExpressionError(Exception):
    pass


def _tokens(text: str) -> list[tuple[str, str]]:
    out, pos = [], 0
    text = text.strip()
    while pos < len(text):
        m = _TOKEN.match(text, pos)
        if not m or m.end() == pos:
            raise ExpressionError(f"cannot tokenize {text[pos:pos + 20]!r} in {text!r}")
        pos = m.end()
        kind = m.lastgroup
        value = m.group(kind)
        out.append((kind, value))
    return out


def truthy(value) -> bool:
    return not (value is None or value is False or value == 0 and not isinstance(value, str) or value == "")


def _number(value):
    if value is None:
        return 0.0
    if isinstance(value, bool):
        return 1.0 if value else 0.0
    if isinstance(value, (int, float)):
        return float(value)
    try:
        return float(value) if value.strip() != "" else 0.0
    except ValueError:
        return math.nan


def loose_equal(a, b) -> bool:
    if type(a) is type(b) or (isinstance(a, (int, float)) and isinstance(b, (int, float)) and not isinstance(a, bool) and not isinstance(b, bool)):
        if isinstance(a, str):
            return a.lower() == b.lower()
        return a == b
    if a is None or b is None:
        return _number(a) == _number(b) if (a is None and not isinstance(b, str)) or (b is None and not isinstance(a, str)) else False
    x, y = _number(a), _number(b)
    return not math.isnan(x) and not math.isnan(y) and x == y


class _Parser:
    def __init__(self, tokens, ctx):
        self.t, self.i, self.ctx = tokens, 0, ctx

    def peek(self):
        return self.t[self.i] if self.i < len(self.t) else (None, None)

    def take(self):
        tok = self.t[self.i]
        self.i += 1
        return tok

    def expect(self, value):
        kind, got = self.take()
        if got != value:
            raise ExpressionError(f"expected {value!r}, got {got!r}")

    def parse(self):
        value = self.or_()
        if self.i != len(self.t):
            raise ExpressionError(f"unexpected {self.t[self.i]!r}")
        return value

    def or_(self):
        left = self.and_()
        while self.peek() == ("op", "||"):
            self.take()
            right = self.and_()
            left = left if truthy(left) else right
        return left

    def and_(self):
        left = self.eq()
        while self.peek() == ("op", "&&"):
            self.take()
            right = self.eq()
            left = right if truthy(left) else left
        return left

    def eq(self):
        left = self.unary()
        while self.peek() in (("op", "=="), ("op", "!=")):
            op = self.take()[1]
            right = self.unary()
            result = loose_equal(left, right)
            left = result if op == "==" else not result
        return left

    def unary(self):
        if self.peek() == ("op", "!"):
            self.take()
            return not truthy(self.unary())
        return self.primary()

    def primary(self):
        kind, value = self.take()
        if kind == "num":
            return float(value) if "." in value else int(value)
        if kind == "str":
            return value[1:-1].replace("''", "'")
        if value == "(":
            inner = self.or_()
            self.expect(")")
            return inner
        if kind == "id":
            if self.peek() == ("op", "("):
                self.take()
                args = []
                if self.peek() != ("op", ")"):
                    args.append(self.or_())
                    while self.peek() == ("op", ","):
                        self.take()
                        args.append(self.or_())
                self.expect(")")
                return self.call(value, args)
            if value == "true":
                return True
            if value == "false":
                return False
            if value == "null":
                return None
            return self.lookup(value)
        raise ExpressionError(f"unexpected token {value!r}")

    def lookup(self, dotted):
        node = self.ctx
        for part in dotted.split("."):
            if isinstance(node, dict) and part in node:
                node = node[part]
            else:
                return None
        return node

    def call(self, name, args):
        lowered = name.lower()
        if lowered == "cancelled":
            return bool(self.ctx.get("_cancelled", False))
        if lowered == "always":
            return True
        if lowered == "success":
            return not self.ctx.get("_failed", False)
        if lowered == "startswith":
            return str(args[0] or "").lower().startswith(str(args[1] or "").lower())
        if lowered == "contains":
            return str(args[1] or "").lower() in str(args[0] or "").lower()
        if lowered == "format":
            text = str(args[0])
            for index, arg in enumerate(args[1:]):
                text = text.replace("{" + str(index) + "}", str(arg))
            return text
        raise ExpressionError(f"unsupported function {name}()")


def evaluate(expression: str, ctx: dict):
    return _Parser(_tokens(expression), ctx).parse()


_TEMPLATE = re.compile(r"\$\{\{(.*?)\}\}", re.S)


def render(text, ctx):
    """A workflow value: either a bare expression (`if:`) or text with ${{ }} parts."""
    if not isinstance(text, str):
        return text
    stripped = text.strip()
    parts = _TEMPLATE.findall(stripped)
    if not parts:
        return stripped
    if len(parts) == 1 and _TEMPLATE.fullmatch(stripped):
        return evaluate(parts[0], ctx)
    return _TEMPLATE.sub(lambda m: str(evaluate(m.group(1), ctx)), stripped)


def condition(text, ctx) -> bool:
    """The value of an `if:` (no ${{ }} required; a lone ${{ }} is accepted)."""
    if isinstance(text, bool):
        return text
    stripped = str(text).strip()
    match = _TEMPLATE.fullmatch(stripped)
    return truthy(evaluate(match.group(1) if match else stripped, ctx))
