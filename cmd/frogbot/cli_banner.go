package main

import (
	"fmt"
	"os"
	"strings"
)

// 26x8 极简瑞士块体英文字标 FROG▪（每两行合成一行 Unicode 半块字符，共 4 行）
// 颜色代号：
//   . 透明
//   W 字母主体（自适应终端默认前景色加粗，深色/浅色终端均协调）
//   C 右下角终端方块光标（柔和灰阶 256-color 244）
var frogPixelArt = []string{
	"WWWWW.WWWW...WWW...WWWW...",
	"WWWWW.WWWWW.WWWWW.WWWWW...",
	"WW....WW.WW.WW.WW.WW......",
	"WWWW..WWWWW.WW.WW.WW......",
	"WWWW..WWWW..WW.WW.WW.WW...",
	"WW....WW.WW.WW.WW.WW.WW...",
	"WW....WW.WW.WWWWW.WWWWW.CC",
	"WW....WW.WW..WWW...WWWW.CC",
}

func useANSIColor() bool {
	if os.Getenv("NO_COLOR") != "" || strings.EqualFold(os.Getenv("TERM"), "dumb") {
		return false
	}
	return isTerminal(os.Stdout)
}

func frogCellANSI(ch byte, isBg bool) (string, bool) {
	switch ch {
	case 'W':
		if isBg {
			return "49", true
		}
		return "1;39", true
	case 'C':
		if isBg {
			return "48;5;244", true
		}
		return "0;38;5;244", true
	default:
		return "", false
	}
}

// renderFrogLogoLines 将极简英文字标 FROG▪ 渲染为 4 行终端半块方块画。
func renderFrogLogoLines(color bool) []string {
	rows := len(frogPixelArt)
	cols := len(frogPixelArt[0])
	out := make([]string, 0, (rows+1)/2)

	for y := 0; y < rows; y += 2 {
		var b strings.Builder
		for x := 0; x < cols; x++ {
			top := frogPixelArt[y][x]
			bot := byte('.')
			if y+1 < rows {
				bot = frogPixelArt[y+1][x]
			}

			if !color {
				tOn := top != '.'
				bOn := bot != '.'
				switch {
				case tOn && bOn:
					b.WriteString("█")
				case tOn:
					b.WriteString("▀")
				case bOn:
					b.WriteString("▄")
				default:
					b.WriteByte(' ')
				}
				continue
			}

			tfg, tHas := frogCellANSI(top, false)
			bfg, bHas := frogCellANSI(bot, false)
			switch {
			case !tHas && !bHas:
				b.WriteString("\x1b[0m ")
			case tHas && !bHas:
				fmt.Fprintf(&b, "\x1b[0;%sm▀", tfg)
			case !tHas && bHas:
				fmt.Fprintf(&b, "\x1b[0;%sm▄", bfg)
			case top == bot:
				fmt.Fprintf(&b, "\x1b[0;%sm█", tfg)
			default:
				bbg, _ := frogCellANSI(bot, true)
				fmt.Fprintf(&b, "\x1b[0;%s;%sm▀", tfg, bbg)
			}
		}
		if color {
			b.WriteString("\x1b[0m")
		}
		out = append(out, b.String())
	}
	return out
}

// renderFrogBanner 把 4 行 FROG▪ 字母徽标画在左侧，右侧并排展示状态或标题文本。
func renderFrogBanner(infoLines []string, color bool) string {
	logo := renderFrogLogoLines(color)
	n := len(logo)
	if len(infoLines) > n {
		n = len(infoLines)
	}
	padEmpty := strings.Repeat(" ", len(frogPixelArt[0]))
	var b strings.Builder
	for i := 0; i < n; i++ {
		left := padEmpty
		if i < len(logo) {
			left = logo[i]
		}
		right := ""
		if i < len(infoLines) {
			right = infoLines[i]
		}
		if right != "" {
			fmt.Fprintf(&b, "  %s   %s\n", left, right)
		} else {
			fmt.Fprintf(&b, "  %s\n", left)
		}
	}
	return b.String()
}
