"""Minimal VT screen emulator, enough for ConPTY output (test-only)."""
import re

CSI = re.compile(r"\x1b\[([0-9;?<>=! ]*)([@-~])")
OSC = re.compile(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)")


class Screen:
    def __init__(self, columns, rows):
        self.columns, self.rows = columns, rows
        self.grid = self._blank_grid()
        self.x = self.y = 0
        self.scrollback = []
        self.saved = (0, 0)
        self.alternate = None

    def _blank_line(self):
        return [" "] * self.columns

    def _blank_grid(self):
        return [self._blank_line() for _ in range(self.rows)]

    def _line(self, y):
        return "".join(self.grid[y]).rstrip()

    def _scroll(self):
        self.scrollback.append(self._line(0))
        self.grid.pop(0)
        self.grid.append(self._blank_line())

    def _line_feed(self):
        if self.y == self.rows - 1:
            self._scroll()
        else:
            self.y += 1

    def feed(self, text):
        index, length = 0, len(text)
        while index < length:
            char = text[index]
            if char == "\x1b":
                follower = text[index + 1] if index + 1 < length else ""
                pattern = CSI if follower == "[" else OSC if follower == "]" else None
                if pattern is not None:
                    match = pattern.match(text, index)
                    if not match:
                        index += 2
                        continue
                    if pattern is CSI:
                        self._control(match.group(1), match.group(2))
                    index = match.end()
                    continue
                if follower == "7":
                    self.saved = (self.x, self.y)
                elif follower == "8":
                    self.x, self.y = self.saved
                elif follower in "()":
                    index += 1
                index += 2
                continue
            if char == "\r":
                self.x = 0
            elif char == "\n":
                self._line_feed()
            elif char == "\b":
                self.x = max(0, self.x - 1)
            elif char == "\t":
                self.x = min(self.columns - 1, (self.x // 8 + 1) * 8)
            elif char >= " ":
                if self.x >= self.columns:
                    self.x = 0
                    self._line_feed()
                self.grid[self.y][self.x] = char
                self.x += 1
            index += 1

    def _control(self, parameters, final):
        private = parameters.startswith("?")
        stripped = parameters.strip("?<>=! ")
        numbers = [int(p) if p.isdigit() else 0 for p in stripped.split(";")] if stripped else []
        first = numbers[0] if numbers else 0
        count = first or 1
        column = min(self.x, self.columns - 1)
        if final in "Hf":
            row = numbers[0] if numbers and numbers[0] else 1
            col = numbers[1] if len(numbers) > 1 and numbers[1] else 1
            self.y = min(self.rows - 1, row - 1)
            self.x = min(self.columns - 1, col - 1)
        elif final == "A":
            self.y = max(0, self.y - count)
        elif final == "B":
            self.y = min(self.rows - 1, self.y + count)
        elif final == "C":
            self.x = min(self.columns - 1, self.x + count)
        elif final == "D":
            self.x = max(0, self.x - count)
        elif final == "G":
            self.x = min(self.columns - 1, count - 1)
        elif final == "d":
            self.y = min(self.rows - 1, count - 1)
        elif final == "J":
            if first == 0:
                self.grid[self.y][column:] = [" "] * (self.columns - column)
                for y in range(self.y + 1, self.rows):
                    self.grid[y] = self._blank_line()
            elif first == 2:
                self.grid = self._blank_grid()
            elif first == 3:
                self.scrollback.clear()
        elif final == "K":
            if first == 0:
                self.grid[self.y][column:] = [" "] * (self.columns - column)
            elif first == 1:
                self.grid[self.y][: column + 1] = [" "] * (column + 1)
            else:
                self.grid[self.y] = self._blank_line()
        elif final == "X":
            for k in range(column, min(self.columns, column + count)):
                self.grid[self.y][k] = " "
        elif final == "L":
            for _ in range(count):
                self.grid.insert(self.y, self._blank_line())
                self.grid.pop()
        elif final == "M":
            for _ in range(count):
                self.grid.pop(self.y)
                self.grid.append(self._blank_line())
        elif final == "S":
            for _ in range(count):
                self._scroll()
        elif final in "hl" and private and first in (47, 1047, 1049):
            if final == "h" and self.alternate is None:
                self.alternate = (self.grid, self.x, self.y)
                self.grid = self._blank_grid()
                self.x = self.y = 0
            elif final == "l" and self.alternate is not None:
                self.grid, self.x, self.y = self.alternate
                self.alternate = None

    def snapshot(self, history=0):
        lines = [self._line(y) for y in range(self.rows)]
        while lines and not lines[-1]:
            lines.pop()
        before = self.scrollback[-history:] if history else []
        return "\n".join(before + lines)
