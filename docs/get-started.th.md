# เริ่มต้นใช้งาน

[English](get-started.md)

แสดงสถานะเซิร์ฟเวอร์ Linux ในแอป Node.js ของคุณเอง สองขั้นแรกใช้เวลาราว 5 นาที

สิ่งที่ต้องมี:

- เซิร์ฟเวอร์ Ubuntu 22.04, 24.04 หรือ Debian 12, 13 ที่คุณใช้ `sudo` ได้
- Node.js 24 ขึ้นไป จะอยู่บนเซิร์ฟเวอร์หรือบนคอมพิวเตอร์ของคุณก็ได้
- ไฟล์จากหน้า[เวอร์ชัน 0.1.0](https://github.com/arnon-innovation/hostvitals/releases/tag/v0.1.0) ได้แก่ `SHA256SUMS`, `hostvitals-sdk-0.1.0.tgz` และไฟล์ `hostvitals-agent` ที่ตรงกับเซิร์ฟเวอร์ของคุณ คือ `amd64` สำหรับ CPU ของ Intel และ AMD หรือ `arm64` สำหรับ ARM

## 1. ติดตั้ง agent

คัดลอกไฟล์ checksum และ agent ไปไว้บนเซิร์ฟเวอร์:

```bash
scp SHA256SUMS hostvitals-agent-0.1.0-linux-*.tar.gz you@your-server:
```

เข้าสู่เซิร์ฟเวอร์ แล้วตรวจว่าไฟล์ถูกต้อง:

```bash
sha256sum --check --ignore-missing SHA256SUMS
```

ต้องขึ้นว่า `OK` แล้วจึงติดตั้ง:

```bash
tar xzf hostvitals-agent-0.1.0-linux-$(dpkg --print-architecture).tar.gz
sudo ./hostvitals-agent-0.1.0-linux-*/install.sh
```

ดู token ที่สร้างไว้สำหรับเซิร์ฟเวอร์นี้ คุณต้องใช้ในขั้นถัดไป และควรเก็บให้ดีเหมือนรหัสผ่าน

```bash
sudo cat /etc/hostvitals-agent/tokens
```

## 2. อ่านค่าแรก

ตอนนี้ agent รับการเชื่อมต่อจากในเซิร์ฟเวอร์เท่านั้น ถ้าคุณใช้ Node.js บนคอมพิวเตอร์ของตัวเอง ให้เปิดช่องทางไปยังเซิร์ฟเวอร์ด้วยคำสั่งนี้และเปิดค้างไว้ แล้วทำส่วนที่เหลือของขั้นนี้ในหน้าต่าง terminal ที่สอง

```bash
ssh -N -L 9443:127.0.0.1:9443 you@your-server
```

ในโฟลเดอร์ที่มีไฟล์ `hostvitals-sdk-0.1.0.tgz` ให้สร้างแอปเล็ก ๆ:

```bash
mkdir hostvitals-demo
cd hostvitals-demo
npm init -y
npm install ../hostvitals-sdk-0.1.0.tgz
```

สร้างไฟล์ `.env` แล้วใส่ token ของคุณ ห้าม commit ไฟล์นี้

```ini
HOSTVITALS_TOKEN=paste-your-token-here
```

สร้างไฟล์ `demo.mjs`:

```js
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({
  url: "http://127.0.0.1:9443",
  token: process.env.HOSTVITALS_TOKEN,
});

const { hostname } = await server.info();
const { cpu, memory } = await server.snapshot({ include: ["cpu", "memory"] });
console.log(`${hostname}: CPU ${percent(cpu.usedRatio)}, memory ${percent(memory.usedRatio)}`);

// A value the server cannot report is null, never 0.
function percent(ratio) {
  return ratio === null ? "unknown" : `${Math.round(ratio * 100)}%`;
}
```

รันแอป:

```bash
node --env-file=.env demo.mjs
```

คุณจะเห็นข้อความคล้าย `web-1: CPU 3%, memory 41%` ถ้า CPU ขึ้นว่า `unknown` แปลว่า agent เพิ่งเริ่มทำงาน ให้รอ 5 วินาทีแล้วลองใหม่

อ่านต่อได้ว่า [SDK ทำอะไรได้อีก](../sdk/README.md) (ภาษาอังกฤษ) เช่น อ่านต่อเนื่อง จัดการ error และยกเลิกคำขอ

## 3. เชื่อมต่อจากเครื่องอื่น

ถ้าแอปอยู่คนละเครื่องกับเซิร์ฟเวอร์ agent ต้องมีใบรับรอง เพื่อไม่ให้ใครระหว่างทางอ่าน token ได้ ถ้ามีใบรับรองสำหรับชื่อของเซิร์ฟเวอร์อยู่แล้ว ให้ใช้ใบนั้นและข้ามคำสั่งแรก

บนเซิร์ฟเวอร์ ให้สร้างใบรับรองที่มีอายุหนึ่งปี โดยเปลี่ยน `203.0.113.10` เป็น IP ที่แอปของคุณจะใช้เชื่อมต่อ:

```bash
sudo openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=hostvitals" -addext "subjectAltName=IP:203.0.113.10" -keyout /etc/hostvitals-agent/tls.key -out /etc/hostvitals-agent/tls.crt
```

ให้ agent อ่าน key ได้ รับการเชื่อมต่อจากเครื่องอื่น และใช้ใบรับรองนี้ หลังจากนี้ agent จะตอบเฉพาะ `https://` ดังนั้น `demo.mjs` จากขั้นที่ 2 จะใช้ไม่ได้:

```bash
sudo chgrp hostvitals-agent /etc/hostvitals-agent/tls.key
sudo chmod 640 /etc/hostvitals-agent/tls.key
sudo sed -i 's/^listen .*/listen = 0.0.0.0:9443/; s/^#tls-/tls-/' /etc/hostvitals-agent/config
sudo systemctl restart hostvitals-agent
```

ตัวติดตั้งไม่แตะ firewall ของคุณ ให้เปิด TCP port 9443 เอง และเปิดเฉพาะเครื่องที่รันแอป

แสดงใบรับรอง แล้วบันทึกเป็นไฟล์ `tls.crt` ในโฟลเดอร์ `hostvitals-demo` ใบรับรองไม่ใช่ความลับ แต่ key เป็นความลับและต้องอยู่บนเซิร์ฟเวอร์เท่านั้น

```bash
sudo cat /etc/hostvitals-agent/tls.crt
```

ในโฟลเดอร์เดียวกัน ให้สร้างไฟล์ `remote.mjs` ซึ่งใช้ที่อยู่ใหม่และเชื่อถือใบรับรองนั้น:

```js
import { readFileSync } from "node:fs";
import { HostvitalsClient } from "hostvitals-sdk";

const server = new HostvitalsClient({
  url: "https://203.0.113.10:9443",
  token: process.env.HOSTVITALS_TOKEN,
  ca: readFileSync("tls.crt", "utf8"),
});

console.log(await server.info());
```

รันแอป:

```bash
node --env-file=.env remote.mjs
```

คุณจะเห็นชื่อและเวอร์ชันของเซิร์ฟเวอร์ ถ้าใช้ใบรับรองจากผู้ออกใบรับรองสาธารณะ ไม่ต้องใส่ `ca` เมื่อจะต่ออายุใบรับรอง ให้แทนที่ไฟล์เดิมแล้วรัน `sudo systemctl reload hostvitals-agent`

## ใช้กับ Prometheus

Prometheus อ่านค่าจาก agent ได้โดยตรงที่ `/metrics` ให้เก็บ token ในไฟล์ที่ Prometheus อ่านได้ แล้วเพิ่มส่วนนี้ใน `prometheus.yml`:

```yaml
scrape_configs:
  - job_name: hostvitals
    authorization:
      credentials_file: /etc/prometheus/hostvitals-token
    static_configs:
      - targets: ["127.0.0.1:9443"]
```

ถ้า agent ใช้ใบรับรอง ให้เพิ่ม `scheme: https` ด้วย และถ้าคุณสร้างใบรับรองเอง ให้ตั้ง `ca_file` ใน `tls_config`

## เมื่อมีปัญหา

| สิ่งที่เห็น | วิธีแก้ |
| --- | --- |
| `ConnectionError` และ `ECONNREFUSED` | agent ไม่ได้ทำงาน หรือช่องทาง ssh ปิดไปแล้ว บนเซิร์ฟเวอร์ให้รัน `sudo systemctl status hostvitals-agent` |
| `ConnectionError` เรื่องใบรับรอง | ตรวจว่า `ca` คือไฟล์ `tls.crt` ของเซิร์ฟเวอร์นั้น และที่อยู่ใน `url` ตรงกับในใบรับรอง |
| `ApiError` และ "does not look like an agent" | ถ้า agent ใช้ใบรับรอง `url` ต้องขึ้นต้นด้วย `https://` ถ้าไม่ได้ใช้ แปลว่ามีโปรแกรมอื่นตอบอยู่ที่ที่อยู่นั้น |
| `TimeoutError` | firewall น่าจะปิด port 9443 อยู่ |
| `AuthError` | คัดลอก token ใหม่โดยไม่ให้มีช่องว่าง แต่ละเซิร์ฟเวอร์มี token ของตัวเอง |
| `ApiError` และ `rate_limited` | มีการเรียกด้วย token เดียวกันเกิน 10 ครั้งต่อวินาที SDK รอและลองใหม่ให้แล้ว |
| agent ไม่เริ่มทำงาน | ดูสาเหตุด้วย `sudo journalctl -u hostvitals-agent -n 5` |
| บางค่าเป็น `null` | เซิร์ฟเวอร์ไม่มีค่านั้น หรือ agent เพิ่งเริ่มทำงาน ค่าอื่นยังใช้ได้ตามปกติ |

ถ้าต้องการลบ agent ให้รัน `sudo ./install.sh --uninstall` ในโฟลเดอร์ที่แตกไฟล์ไว้ ส่วนการตั้งค่าและการเปลี่ยน token ดูได้ใน[คู่มือของ agent](../agent/README.md) (ภาษาอังกฤษ)
