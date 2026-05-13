# BÁO CÁO BÀI TẬP [SÁNG TẠO] - ĐIỀU PHỐI GIƯỜNG BỆNH "1 CHẠM"

**Vai trò:** Database Developer  
**Bối cảnh:** Giải quyết tình trạng đụng độ dữ liệu (Race Condition) khi y tá thao tác chuyển giường thủ công trong giờ cao điểm. Giải pháp là đưa toàn bộ logic xuống tầng CSDL, sử dụng kiến trúc Module (Master - Helper Procedures) để đảm bảo tính toàn vẹn và an toàn (ACID).

---

## PHẦN A: BẢN VẼ THIẾT KẾ KIẾN TRÚC

### 1. Flowchart: Sơ đồ luồng xử lý dữ liệu
Luồng xử lý bên trong **Procedure Master** được thiết kế tuyến tính với 3 chốt kiểm tra (bẫy dữ liệu) nghiêm ngặt trước khi thực hiện giao dịch chính:

* **[BẮT ĐẦU]** Nhận Input: `Patient_ID` (Bệnh nhân) và `New_Dept_ID` (Khoa mới).
* 🔴 **Chốt 1 (Bẫy Khoa Ảo):** Kiểm tra `New_Dept_ID` có trong bảng `Departments` không?
    * ❌ *Không tồn tại:* Hủy giao dịch ➔ Báo lỗi "Mã khoa không tồn tại".
    * ✔️ *Tồn tại:* Lấy tên Khoa và đi tiếp.
* 🔴 **Chốt 2 (Bẫy Hồ Sơ):** Kiểm tra trạng thái của bệnh nhân trong bảng `Appointments`.
    * ❌ *Trạng thái 'Completed':* Hủy giao dịch ➔ Báo lỗi "Bệnh nhân đã xuất viện".
    * ✔️ *Trạng thái 'Pending':* Đi tiếp.
* 🔴 **Chốt 3 (Bẫy Overbooking):** Gọi **Procedure Phụ** để dò tìm giường trống.
    * ❌ *Trả về NULL:* Hủy giao dịch ➔ Báo lỗi "Từ chối: Khoa [Tên Khoa] đã hết giường" (Giữ nguyên giường cũ).
    * ✔️ *Trả về Mã giường:* Đi tiếp.
* **[GIAO DỊCH CHÍNH]** Thực thi đổi giường an toàn:
    * *Action 1:* Cập nhật bảng `Beds`, `SET patient_id = NULL` tại giường cũ.
    * *Action 2:* Cập nhật bảng `Beds`, `SET patient_id = Patient_ID` tại giường mới.
* **[KẾT THÚC]** Trả về `Mã giường mới` và thông báo "Chuyển khoa thành công".

### 2. Thiết kế Giao tiếp (Communication Design)
Để hai Procedure có thể "nói chuyện" được với nhau mà không gộp chung code, ta thiết kế như sau:
* **Procedure Phụ (Helper):** Nhận tham số `IN` là mã khoa, và bắt buộc dùng tham số **`OUT`** để trả mã giường tìm được ra ngoài.
* **Procedure Master:** Gọi Procedure Phụ và truyền một biến nội bộ (`DECLARE`) vào vị trí của tham số `OUT` đó. Biến này đóng vai trò như một chiếc "giỏ trống" để hứng kết quả do Procedure Phụ ném ra, sau đó Master sẽ dùng kết quả trong giỏ để thực thi các lệnh tiếp theo.

---

## PHẦN B: TRIỂN KHAI MÃ NGUỒN & KIỂM THỬ

### 1. Source Code hoàn chỉnh

```sql
DELIMITER //

-- =====================================================================
-- MODULE 1: PROCEDURE PHỤ (Helper) - Dò tìm giường trống
-- =====================================================================
DROP PROCEDURE IF EXISTS FindEmptyBed //

CREATE PROCEDURE FindEmptyBed(
    IN p_dept_id INT,
    OUT p_empty_bed_id INT
)
BEGIN
    -- Khởi tạo mặc định là NULL
    SET p_empty_bed_id = NULL;
    
    -- Lấy 1 giường trống đầu tiên của Khoa được yêu cầu
    SELECT bed_id INTO p_empty_bed_id
    FROM Beds
    WHERE dept_id = p_dept_id AND patient_id IS NULL
    ORDER BY bed_id ASC
    LIMIT 1;
END //

-- =====================================================================
-- MODULE 2: PROCEDURE CHÍNH (Master) - Điều phối chuyển giường
-- =====================================================================
DROP PROCEDURE IF EXISTS TransferPatientBed //

CREATE PROCEDURE TransferPatientBed(
    IN p_patient_id INT,
    IN p_new_dept_id INT,
    OUT p_new_bed_id INT,
    OUT p_status_message VARCHAR(255)
)
BEGIN
    -- Khai báo biến nội bộ
    DECLARE v_dept_name VARCHAR(100);
    DECLARE v_patient_status VARCHAR(20);
    DECLARE v_old_bed_id INT;

    SET p_new_bed_id = NULL;

    -- CHỐT 1: Bẫy Mã Khoa
    SELECT dept_name INTO v_dept_name 
    FROM Departments WHERE dept_id = p_new_dept_id;

    IF v_dept_name IS NULL THEN
        SET p_status_message = 'Lỗi: Mã khoa chuyển đến không tồn tại.';
    ELSE
        -- CHỐT 2: Bẫy Bệnh nhân xuất viện
        SELECT status INTO v_patient_status
        FROM Appointments
        WHERE patient_id = p_patient_id
        ORDER BY appointment_date DESC LIMIT 1;

        IF v_patient_status = 'Completed' THEN
            SET p_status_message = 'Lỗi: Hủy giao dịch. Bệnh nhân đã làm thủ tục xuất viện.';
        ELSE
            -- Lấy ID giường cũ để lát nữa giải phóng
            SELECT bed_id INTO v_old_bed_id 
            FROM Beds WHERE patient_id = p_patient_id LIMIT 1;

            IF v_old_bed_id IS NULL THEN
                SET p_status_message = 'Lỗi: Bệnh nhân hiện không nằm trên giường bệnh nào.';
            ELSE
                -- CHỐT 3: Gọi Helper hứng mã giường trống (Bẫy Overbooking)
                CALL FindEmptyBed(p_new_dept_id, p_new_bed_id);

                IF p_new_bed_id IS NULL THEN
                    SET p_status_message = CONCAT('Từ chối: Khoa ', v_dept_name, ' đã hết giường trống.');
                ELSE
                    -- GIAO DỊCH CHÍNH: An toàn thực hiện đổi giường
                    UPDATE Beds SET patient_id = NULL WHERE bed_id = v_old_bed_id;
                    UPDATE Beds SET patient_id = p_patient_id WHERE bed_id = p_new_bed_id;

                    SET p_status_message = CONCAT('Thành công: Đã chuyển bệnh nhân sang ', v_dept_name, '.');
                END IF;
            END IF;
        END IF;
    END IF;
END //

DELIMITER ;
-- 1. Kịch bản Thành công (Chuyển Bệnh nhân 1 sang Khoa Nội - đang có giường 201 trống)
CALL TransferPatientBed(1, 2, @new_bed1, @msg1);
SELECT @new_bed1 AS New_Bed, @msg1 AS Status;

-- 2. Kịch bản Bẫy Overbooking (Chuyển Bệnh nhân 1 vào Khoa ICU - giường duy nhất đã có người)
CALL TransferPatientBed(1, 3, @new_bed2, @msg2);
SELECT @new_bed2 AS New_Bed, @msg2 AS Status;
-- Kết quả kỳ vọng: Từ chối do hết giường, dữ liệu giường cũ không bị mất.

-- 3. Kịch bản Bẫy Bệnh nhân xuất viện (Bệnh nhân 2 có status là 'Completed')
CALL TransferPatientBed(2, 1, @new_bed3, @msg3);
SELECT @new_bed3 AS New_Bed, @msg3 AS Status;
-- Kết quả kỳ vọng: Báo lỗi bệnh nhân đã xuất viện.

-- 4. Kịch bản Invalid Dept_ID (Chuyển vào Khoa mã số 99 không tồn tại)
CALL TransferPatientBed(1, 99, @new_bed4, @msg4);
SELECT @new_bed4 AS New_Bed, @msg4 AS Status;
-- Kết quả kỳ vọng: Báo lỗi mã khoa không tồn tại.
