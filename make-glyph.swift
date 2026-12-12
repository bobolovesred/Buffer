#!/usr/bin/env swift
// Рисует шаблонную иконку для меню-бара: Assets/MenuBarIcon.pdf + превью PNG.
// Все координаты — в сетке 18×18, дальше масштабируется вектором.

import AppKit
import CoreGraphics
import Foundation

let grid: CGFloat = 18

func addRounded(_ path: CGMutablePath, _ rect: CGRect, _ radius: CGFloat) {
    path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
}

func drawGlyph(in ctx: CGContext) {
    ctx.saveGState()
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))

    // Задний лист — выглядывает справа.
    let back = CGMutablePath()
    addRounded(back, CGRect(x: 4.9, y: 2.6, width: 10.4, height: 11.4), 2.2)
    ctx.addPath(back)
    ctx.setLineWidth(1.1)
    ctx.strokePath()

    // Передний планшет.
    let body = CGMutablePath()
    addRounded(body, CGRect(x: 2.6, y: 1.7, width: 10.4, height: 12.6), 2.4)
    ctx.addPath(body)
    ctx.fillPath()

    // Полоски «текста» — вырезаем из заливки.
    ctx.setBlendMode(.clear)
    for y in [4.4, 7.0, 9.6] as [CGFloat] {
        let line = CGMutablePath()
        addRounded(line, CGRect(x: 4.5, y: y, width: 6.6, height: 1.05), 0.5)
        ctx.addPath(line)
        ctx.fillPath()
    }
    ctx.setBlendMode(.normal)

    // Зажим сверху и дырка в нём.
    let clip = CGMutablePath()
    addRounded(clip, CGRect(x: 5.9, y: 13.1, width: 4.8, height: 2.7), 1.2)
    ctx.addPath(clip)
    ctx.fillPath()

    ctx.setBlendMode(.clear)
    let hole = CGMutablePath()
    hole.addEllipse(in: CGRect(x: 7.6, y: 13.75, width: 1.4, height: 1.4))
    ctx.addPath(hole)
    ctx.fillPath()

    ctx.setBlendMode(.normal)
    ctx.restoreGState()
}

func makeContext(size: Int) -> CGContext? {
    CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
}

// 1. Векторный PDF для бандла.
let pdfURL = URL(fileURLWithPath: "Assets/MenuBarIcon.pdf")
var box = CGRect(x: 0, y: 0, width: grid, height: grid)
guard let consumer = CGDataConsumer(url: pdfURL as CFURL),
      let pdf = CGContext(consumer: consumer, mediaBox: &box, nil) else {
    print("не смог создать PDF")
    exit(1)
}
pdf.beginPDFPage(nil)
drawGlyph(in: pdf)
pdf.endPDFPage()
pdf.closePDF()
print("→ Assets/MenuBarIcon.pdf")

// 2. Превью, чтобы посмотреть глазами.
for size in [512, 72, 36, 18] {
    guard let ctx = makeContext(size: size) else { continue }
    let scale = CGFloat(size) / grid
    ctx.scaleBy(x: scale, y: scale)
    drawGlyph(in: ctx)
    guard let image = ctx.makeImage() else { continue }
    let url = URL(fileURLWithPath: "Assets/glyph-\(size).png")
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("→ Assets/glyph-\(size).png")
}
