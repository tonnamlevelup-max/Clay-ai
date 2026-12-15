import SwiftUI

/// "What's new in Clay 10": shown once after updating, and from Settings → About.
struct WhatsNewView: View {
    static let version = "10.0"
    var onDone: () -> Void

    @State private var appeared = false
    @State private var confetti = 0

    private struct Item: Identifiable {
        let id = UUID()
        let icon: String
        let color: Color
        let title: String
        let detail: String
    }

    private struct ChangeGroup: Identifiable {
        let id = UUID()
        let title: String
        let items: [Item]
    }

    private var groups: [ChangeGroup] { [
        ChangeGroup(title: tr("ใหม่ใน v10"), items: [
            Item(icon: "brain", color: FX.violet, title: tr("Auto ฉลาดขึ้น"),
                 detail: tr("ดูคำถามแล้วเลือกโมเดลที่เหมาะ ถามสั้นไปตัวเร็ว โค้ดและคณิตไปตัวที่คิดลึก ล้มเมื่อไหร่สลับตัวสำรองให้เอง")),
            Item(icon: "bolt.fill", color: FX.gold, title: tr("ตอบเร็วขึ้น"),
                 detail: tr("คำถามสั้นส่งข้อมูลน้อยลงและคิดน้อยลง คำตอบเริ่มขึ้นเร็วกว่าเดิม")),
            Item(icon: "film.stack", color: FX.sky, title: tr("ย้อนดูสิ่งที่ AI ทำบนเว็บ"),
                 detail: tr("เก็บรูปหน้าจอทุกขั้นที่ AI คลิกหรือพิมพ์ และกดหยุดได้ทุกเมื่อ")),
            Item(icon: "apps.iphone", color: FX.clay, title: tr("Widget ใหม่ + Lock Screen"),
                 detail: tr("ถามเลย แชตล่าสุด โหมดเสียง ใส่ได้ทั้งหน้าจอหลักและหน้าจอล็อก")),
        ]),
        ChangeGroup(title: tr("ตั้งแต่ v9.6"), items: [
            Item(icon: "text.append", color: FX.violet, title: tr("แชตยาวไม่หลุด"),
                 detail: tr("สรุปข้อความเก่าให้เองเมื่อแชตยาว คุยต่อได้ไม่จำกัด")),
            Item(icon: "folder.fill", color: FX.clay, title: tr("Projects และความจำ"),
                 detail: tr("แชตในโปรเจกต์รู้เรื่องกัน AI แก้ความจำที่ล้าสมัยให้เอง")),
            Item(icon: "binoculars.fill", color: FX.sky, title: "Deep Research",
                 detail: tr("ค้นหลายแหล่งแล้วเขียนรายงานยาวพร้อมแหล่งอ้างอิง")),
            Item(icon: "chevron.left.forwardslash.chevron.right", color: .green, title: "Clay Code",
                 detail: tr("ดูโค้ดที่เปลี่ยนแบบสีเขียว/แดง รีวิว Pull Request และสลับ repository ได้")),
            Item(icon: "square.and.arrow.down.on.square", color: FX.rose, title: tr("แชร์เข้า Clay"),
                 detail: tr("แชร์ลิงก์ รูป หรือไฟล์จากแอปอื่นเข้า Clay ได้เลย")),
            Item(icon: "doc.richtext.fill", color: FX.sky, title: "Excel · Word · PowerPoint",
                 detail: tr("สร้างไฟล์ Office ของจริง มีสูตร ตาราง และสไลด์")),
            Item(icon: "doc.on.doc.fill", color: FX.gold, title: tr("ส่งออก Artifact"),
                 detail: tr("บันทึกเป็น PDF หรือรูปภาพ และดูว่าเวอร์ชันไหนเปลี่ยนอะไร")),
            Item(icon: "waveform", color: FX.rose, title: tr("พูดแทรกได้ + วงกลมเสียงแบบของเหลว"),
                 detail: tr("พูดตอน AI กำลังพูด แล้ว AI จะหยุดฟังทันที")),
            Item(icon: "sparkles", color: FX.violet, title: tr("เอฟเฟกต์และเสียง"),
                 detail: tr("ข้อความเฟดขึ้น รูปค่อยๆ ปรากฏ ขอบจอเรืองแสง ธีม Aurora และเสียงเล็กๆ")),
        ]),
    ] }

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 26) {
                    hero
                    ForEach(Array(groups.enumerated()), id: \.element.id) { gi, group in
                        VStack(alignment: .leading, spacing: 14) {
                            Text(group.title)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                                .textCase(.uppercase)
                                .padding(.leading, 4)
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { ii, item in
                                animatedRow(item, order: gi * 4 + ii)
                            }
                        }
                    }
                    credit
                    Color.clear.frame(height: 90)
                }
                .padding(.horizontal, 22)
                .padding(.top, 40)
            }
            VStack {
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onDone()
                } label: {
                    Text(tr("เริ่มใช้ Clay 10"))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(
                            LinearGradient(colors: [FX.clay, FX.rose, FX.violet], startPoint: .leading, endPoint: .trailing),
                            in: Capsule()
                        )
                        .shadow(color: FX.rose.opacity(0.35), radius: 16, y: 6)
                }
                .buttonStyle(.pressable)
                .padding(.horizontal, 22)
                .padding(.bottom, 18)
            }
            ConfettiBurst(trigger: confetti)
        }
        .onAppear {
            withAnimation { appeared = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                confetti += 1
                SoundFX.shared.play(.success)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [FX.rose.opacity(0.45), .clear], center: .center, startRadius: 4, endRadius: 110))
                    .frame(width: 220, height: 220)
                    .blur(radius: 8)
                    .scaleEffect(appeared ? 1 : 0.4)
                Text("10")
                    .font(.system(size: 108, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [FX.gold, FX.clay, FX.rose, FX.violet],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: FX.clay.opacity(0.4), radius: 18, y: 8)
                    .scaleEffect(appeared ? 1 : 0.3)
                    .rotationEffect(.degrees(appeared ? 0 : -12))
                    .opacity(appeared ? 1 : 0)
            }
            .frame(height: 170)
            .animation(.spring(response: 0.7, dampingFraction: 0.6), value: appeared)

            Text("Clay 10")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            Text(tr("มีอะไรใหม่ ขอบคุณที่ใช้ Clay มาถึงเวอร์ชัน 10 🎉"))
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .opacity(appeared ? 1 : 0)
        .animation(.easeOut(duration: 0.5), value: appeared)
    }

    private func animatedRow(_ item: Item, order: Int) -> some View {
        let delay: Double = 0.35 + Double(order) * 0.05
        let anim: Animation = .spring(response: 0.55, dampingFraction: 0.85).delay(delay)
        return row(item)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 18)
            .animation(anim, value: appeared)
    }

    private func row(_ item: Item) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: item.icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(item.color.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(item.detail)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var credit: some View {
        VStack(spacing: 8) {
            ClayMark(size: 34, progress: 1, dot: true)
                .frame(width: 34, height: 34)
                .foregroundStyle(Theme.accent)
                .colorMultiply(Theme.accent)
            Text(tr("สร้างด้วย ❤️ โดย Claycover'Teams"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(trf("Clay เวอร์ชัน %@", Self.version))
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.top, 8)
    }
}
