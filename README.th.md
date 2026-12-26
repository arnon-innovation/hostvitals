# Hostvitals

[English](README.md)

แสดงสถานะเซิร์ฟเวอร์ Linux ในแอปของคุณเอง ทั้ง CPU, หน่วยความจำ, load, ดิสก์, เครือข่าย และ I/O

```ts
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({ url: "https://web-1.example.com:9443", token: process.env.HOSTVITALS_TOKEN });
const { cpu, memory, disks } = await server.snapshot();
```

**Agent** เป็นโปรแกรมขนาดเล็กที่รันบนแต่ละเซิร์ฟเวอร์และตอบผ่าน HTTP ส่วน **SDK** ใช้อ่านค่าจาก Node.js ไม่มีเซิร์ฟเวอร์กลาง ไม่ต้องสมัครบัญชี และ agent ไม่ส่งข้อมูลออกไปเอง Prometheus ก็อ่านค่าได้เช่นกัน

ระบบนี้ให้เฉพาะค่าปัจจุบัน ถ้าต้องการประวัติ กราฟ และการแจ้งเตือน ให้ใช้ระบบ monitoring เช่น Prometheus หรือ Netdata

> **สถานะ:** เวอร์ชัน 0.1.0 สร้างและทดสอบแล้ว แต่ยังไม่เผยแพร่

**[เริ่มต้นใช้งานใน 5 นาที](docs/get-started.th.md)**

เอกสารส่วนที่เหลือเป็นภาษาอังกฤษ ได้แก่ [agent](agent/README.md), [SDK](sdk/README.md), [API](api/openapi.yaml), [การแจ้งช่องโหว่](SECURITY.md) และ[รายการเปลี่ยนแปลง](CHANGELOG.md) ส่วน[สเปก](docs/specs/agent-sdk.md)เป็นภาษาไทย

## License

[Apache-2.0](LICENSE)
