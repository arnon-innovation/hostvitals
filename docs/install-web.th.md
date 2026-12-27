# ติดตั้งเว็บ

[English](install-web.md)

ดูสถานะเซิร์ฟเวอร์ Linux ทุกเครื่องของคุณใน browser พร้อมประวัติ รายงาน และการแจ้งเตือนทางอีเมล

สิ่งที่ต้องมี:

- เซิร์ฟเวอร์สำหรับเว็บ ที่มี [Docker](https://docs.docker.com/engine/install/), Git และ OpenSSL โดย port 80 และ 443 ต้องเปิดและว่างอยู่
- ชื่อโดเมนที่ชี้มายังเซิร์ฟเวอร์นั้น เช่น `status.example.com`
- เซิร์ฟเวอร์ที่ต้องการดูอย่างน้อยหนึ่งเครื่อง ใช้ Ubuntu 22.04, 24.04 หรือ Debian 12, 13 จะเป็นเครื่องเดียวกับเว็บก็ได้

## 1. ดาวน์โหลดเว็บ

บนเซิร์ฟเวอร์สำหรับเว็บ:

```bash
git clone https://github.com/arnon-innovation/hostvitals.git
cd hostvitals/web/deploy
```

## 2. ตั้งค่า

คำสั่งนี้สร้างไฟล์ `.env` พร้อมความลับใหม่สองค่า ให้เปลี่ยนเป็นชื่อโดเมนของคุณ:

```bash
cat >.env <<END
APP_HOST=status.example.com
SECRET_KEY_BASE=$(openssl rand -hex 64)
POSTGRES_PASSWORD=$(openssl rand -hex 32)
END
chmod 600 .env
```

เก็บสำเนาของ `.env` ไว้ในที่ปลอดภัย เช่น โปรแกรมจัดการรหัสผ่าน ถ้า `SECRET_KEY_BASE` หาย คุณต้องกรอก token ของทุกเซิร์ฟเวอร์ใหม่

การแจ้งเตือนและการตั้งรหัสผ่านใหม่ต้องใช้เมลเซิร์ฟเวอร์ ให้เพิ่มสองบรรทัดนี้ใน `.env` โดยใช้ค่าของคุณ หรือจะเพิ่มภายหลังแล้วทำขั้นที่ 3 ซ้ำก็ได้

```ini
SMTP_URL='smtp://user:password@mail.example.com:587'
MAIL_FROM='hostvitals@example.com'
```

เมลเซิร์ฟเวอร์ต้องรองรับ STARTTLS ซึ่งปกติอยู่ที่ port 587 ส่วน port 465 ใช้ไม่ได้ ถ้าชื่อผู้ใช้หรือรหัสผ่านมีอักขระพิเศษ ให้เขียนแบบเดียวกับในที่อยู่เว็บ เช่น `%40` แทน `@`

## 3. เริ่มใช้งาน

ครั้งแรกใช้เวลาไม่กี่นาที:

```bash
docker compose up -d --build --wait
```

สร้างบัญชีของคุณ:

```bash
docker compose exec app bin/rails "accounts:admin[you@example.com]"
```

เปิดลิงก์ที่แสดงขึ้นมา แล้วตั้งรหัสผ่าน จากนั้นคุณจะเข้าสู่ระบบที่ `https://status.example.com`

## 4. เพิ่มเซิร์ฟเวอร์

บนแต่ละเซิร์ฟเวอร์ที่ต้องการดู ให้ติดตั้ง agent และสร้างใบรับรองตามคู่มืออีกฉบับ โดยทำ[ขั้นที่ 1](get-started.th.md#1-ติดตั้ง-agent) ข้ามขั้นที่ 2 แล้วทำ[ขั้นที่ 3](get-started.th.md#3-เชื่อมต่อจากเครื่องอื่น) จนถึงคำสั่งที่แสดงใบรับรอง เว็บต้องใช้ใบรับรองเสมอ แม้ agent จะอยู่บนเครื่องเดียวกับเว็บ

ใน firewall ให้เปิด port 9443 เฉพาะสำหรับเซิร์ฟเวอร์ของเว็บ

ในเว็บ ให้เลือก **Add server** แล้วกรอก:

| ช่อง | ค่า |
| --- | --- |
| Name | ชื่ออะไรก็ได้ |
| Address | `https://` ตามด้วย IP ที่อยู่ในใบรับรอง และ `:9443` เช่น `https://203.0.113.10:9443` |
| Token | สิ่งที่ `sudo cat /etc/hostvitals-agent/tokens` แสดงบนเซิร์ฟเวอร์นั้น |
| Certificate | สิ่งที่ `sudo cat /etc/hostvitals-agent/tls.crt` แสดงบนเซิร์ฟเวอร์นั้น ถ้าใช้ใบรับรองจากผู้ออกใบรับรองสาธารณะ ให้เว้นว่างไว้ |

เว็บจะลองเชื่อมต่อทันที และบอกสาเหตุถ้าเชื่อมต่อไม่ได้ กราฟจะเริ่มมีข้อมูลหลังจากนั้นไม่กี่นาที

หน้า Setting บอกว่าอีเมลแจ้งเตือนส่งไปที่ไหน ถ้าต้องการทดสอบอีเมล ให้ออกจากระบบแล้วเลือก **Forgot your password?**

## สำรองข้อมูล

ไฟล์สำรองมีบัญชี เซิร์ฟเวอร์ และค่าย้อนหลัง 30 วัน:

```bash
docker compose exec -T db pg_dump -U postgres -Fc hostvitals >hostvitals.dump
```

คัดลอกไฟล์นี้ไปไว้อีกเครื่อง และเก็บแยกจาก `.env` เพราะเมื่ออยู่ด้วยกันจะใช้เข้าถึง agent ได้ทุกเครื่อง

ถ้าต้องการกู้คืน บนเซิร์ฟเวอร์เดิมหรือเครื่องใหม่ที่ใช้ `.env` เดียวกัน:

```bash
docker compose stop app
docker compose up -d --wait db
docker compose exec -T db pg_restore -U postgres -d hostvitals --clean --if-exists <hostvitals.dump
docker compose up -d --wait
```

## อัปเดต

สำรองข้อมูลก่อน แล้วรันในโฟลเดอร์ `hostvitals/web/deploy`:

```bash
git pull
docker compose up -d --build --wait
```

## ใช้ proxy ของคุณเอง

ถ้าเซิร์ฟเวอร์นี้มีเว็บเซิร์ฟเวอร์อยู่แล้ว เช่น nginx ให้เริ่มเฉพาะตัวเว็บ โดยไม่ใช้ส่วนที่รับ port 80 และ 443:

```bash
docker compose up -d --build --wait app
```

แล้วส่ง `https://status.example.com` ไปยัง `http://127.0.0.1:3000` โดย proxy ต้องส่ง header `Host` ต่อมาด้วย ตั้ง `X-Forwarded-For` เป็นที่อยู่ของผู้เข้าชม และพาคนจาก HTTP ไปยัง HTTPS

## เมื่อมีปัญหา

| สิ่งที่เห็น | วิธีแก้ |
| --- | --- |
| `is missing in .env` | ทำขั้นที่ 2 ใหม่ในโฟลเดอร์ `hostvitals/web/deploy` |
| `port is already allocated` หรือ `address already in use` | มีโปรแกรมอื่นใช้ port 80 หรือ 443 อยู่ ให้หยุดโปรแกรมนั้น หรือ[ใช้เป็น proxy](#ใช้-proxy-ของคุณเอง) |
| browser บอกว่าการเชื่อมต่อไม่ปลอดภัย | สร้างใบรับรองไม่สำเร็จ ให้ตรวจว่าชื่อโดเมนชี้มายังเซิร์ฟเวอร์นี้ และ port 80 กับ 443 เปิดอยู่ แล้วดู `docker compose logs https` |
| `Blocked hosts` หรือหน้าว่างที่เป็น error 403 | ชื่อที่ใช้ใน browser ไม่ตรงกับ `APP_HOST` |
| ลิงก์ตั้งรหัสผ่านใช้ไม่ได้แล้ว | ลิงก์ใช้ได้ครั้งเดียวและมีอายุ 6 ชั่วโมง ให้สร้างใหม่ด้วยคำสั่งในขั้นที่ 3 |
| "No answer within 5 seconds" ตอนเพิ่มเซิร์ฟเวอร์ | firewall ของเซิร์ฟเวอร์นั้นไม่ให้เว็บผ่าน port 9443 |
| ไม่ได้รับอีเมล | ดู `docker compose logs app` เว็บจะลองส่งใหม่ราว 4 ชั่วโมง |
| อย่างอื่น | `docker compose ps` บอกว่าส่วนไหนไม่ทำงาน และ `docker compose logs` บอกสาเหตุ |

ถ้าเว็บเองหยุดทำงาน จะส่งการแจ้งเตือนไม่ได้ ควรให้บริการอื่นเฝ้าดู `https://status.example.com/up`

ถ้าต้องการลบเว็บพร้อมข้อมูลทั้งหมด ให้รัน `docker compose down --volumes` ส่วนวิธีทำงานของเว็บดูได้ใน[คู่มือของเว็บ](../web/README.md) (ภาษาอังกฤษ)
