# Hostvitals

[English](README.md)

ดูสถานะเซิร์ฟเวอร์ Linux ของคุณ ทั้ง CPU, หน่วยความจำ, load, ดิสก์, เครือข่าย และ I/O จะดูผ่านเว็บ หรือแสดงค่าในแอปของคุณเองก็ได้

**Agent** เป็นโปรแกรมขนาดเล็กที่รันบนแต่ละเซิร์ฟเวอร์และตอบผ่าน HTTP โดยไม่ส่งข้อมูลออกไปเอง เลือกได้ว่าจะใช้อะไรอ่านค่า:

| | เว็บ | SDK |
| --- | --- | --- |
| เหมาะกับ | ดูเซิร์ฟเวอร์ใน browser | แสดงค่าในแอปของคุณเอง |
| สิ่งที่ได้ | ค่าปัจจุบัน ประวัติ 30 วัน รายงาน และการแจ้งเตือนทางอีเมล | ค่าปัจจุบันใน Node.js |
| รันบน | เซิร์ฟเวอร์ของคุณที่มี Docker | ที่เดียวกับแอปของคุณ |
| เริ่มที่นี่ | **[ติดตั้งเว็บ](docs/install-web.th.md)** | **[เริ่มต้นใช้งานใน 5 นาที](docs/get-started.th.md)** |

ใช้ทั้งสองอย่างกับ agent ตัวเดียวกันได้ และ Prometheus ก็อ่านค่าได้เช่นกัน

ตัวอย่างการอ่านค่าด้วย SDK:

```ts
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({ url: "https://web-1.example.com:9443", token: process.env.HOSTVITALS_TOKEN });
const { cpu, memory, disks } = await server.snapshot();
```

> **สถานะ:** [0.1.0](https://github.com/arnon-innovation/hostvitals/releases/tag/v0.1.0) เป็นเวอร์ชันแรกของ agent และ SDK ก่อนถึง 1.0 เวอร์ชันใหม่อาจเปลี่ยน API ได้ ส่วน SDK ยังไม่อยู่บน npm ให้ติดตั้งจากไฟล์ของเวอร์ชันนี้ เว็บยังไม่ได้ออกเป็นเวอร์ชัน คู่มือจึงให้ build จาก repo นี้

โครงการนี้เริ่มในปี 2014 ในชื่อ Magnifier ซึ่งเป็นแอป Rails และเว็บนี้พัฒนาต่อจากแอปนั้น

เอกสารส่วนที่เหลือเป็นภาษาอังกฤษ ได้แก่ [เว็บ](docs/web-app.md), [agent](agent/README.md), [SDK](sdk/README.md), [API](api/openapi.yaml), [การแจ้งช่องโหว่](SECURITY.md) และ[รายการเปลี่ยนแปลง](CHANGELOG.md) ส่วนสเปกของ [agent กับ SDK](docs/specs/agent-sdk.md) และแผนของ[เว็บ](docs/specs/web-app.md)เป็นภาษาไทย

## License

[Apache-2.0](LICENSE)
