DELIMITER //

-- =====================================================================
-- 1. PROCEDURE PHỤ: Helper chuyên tìm giường trống (FindEmptyBed)
-- =====================================================================
DROP PROCEDURE IF EXISTS FindEmptyBed //

CREATE PROCEDURE FindEmptyBed(
    IN p_dept_id INT,
    OUT p_bed_id INT
)
BEGIN
    -- Khởi tạo mặc định là NULL (đề phòng không tìm thấy)
    SET p_bed_id = NULL;
    
    -- Dò tìm 1 giường trống đầu tiên trong Khoa
    SELECT bed_id INTO p_bed_id
    FROM Beds
    WHERE dept_id = p_dept_id AND patient_id IS NULL
    ORDER BY bed_id ASC
    LIMIT 1;
END //

-- =====================================================================
-- 2. PROCEDURE CHÍNH: Master điều phối chuyển giường (TransferPatientBed)
-- =====================================================================
DROP PROCEDURE IF EXISTS TransferPatientBed //

CREATE PROCEDURE TransferPatientBed(
    IN p_patient_id INT,
    IN p_new_dept_id INT,
    OUT p_new_bed_id INT,
    OUT p_status_message VARCHAR(255)
)
BEGIN
    -- Khai báo các biến cục bộ
    DECLARE v_dept_name VARCHAR(100);
    DECLARE v_patient_status VARCHAR(20);
    DECLARE v_old_bed_id INT;

    -- Khởi tạo giá trị đầu ra mặc định
    SET p_new_bed_id = NULL;

    -- CHỐT 1: Kiểm tra Khoa tồn tại
    SELECT dept_name INTO v_dept_name 
    FROM Departments WHERE dept_id = p_new_dept_id;

    IF v_dept_name IS NULL THEN
        SET p_status_message = 'Lỗi: Mã khoa chuyển đến không tồn tại.';
    ELSE
        -- CHỐT 2: Kiểm tra Bệnh nhân đã xuất viện chưa (Dựa vào Appointments)
        SELECT status INTO v_patient_status
        FROM Appointments
        WHERE patient_id = p_patient_id
        ORDER BY appointment_date DESC LIMIT 1;

        IF v_patient_status = 'Completed' THEN
            SET p_status_message = 'Lỗi: Hủy giao dịch. Bệnh nhân đã làm thủ tục xuất viện.';
        ELSE
            -- Lấy giường cũ của bệnh nhân (để xíu nữa giải phóng)
            SELECT bed_id INTO v_old_bed_id 
            FROM Beds WHERE patient_id = p_patient_id LIMIT 1;

            IF v_old_bed_id IS NULL THEN
                SET p_status_message = 'Lỗi: Bệnh nhân hiện không nằm trên giường bệnh nào.';
            ELSE
                -- CHỐT 3: Gọi Procedure Phụ dò tìm giường trống
                CALL FindEmptyBed(p_new_dept_id, p_new_bed_id);

                -- Xử lý Overbooking
                IF p_new_bed_id IS NULL THEN
                    SET p_status_message = CONCAT('Từ chối: Khoa ', v_dept_name, ' đã hết giường trống.');
                ELSE
                    -- TẤT CẢ HỢP LỆ: Tiến hành Đổi giường (Cập nhật Database)
                    
                    -- Bước A: Giải phóng giường cũ
                    UPDATE Beds SET patient_id = NULL WHERE bed_id = v_old_bed_id;
                    
                    -- Bước B: Gán bệnh nhân vào giường mới
                    UPDATE Beds SET patient_id = p_patient_id WHERE bed_id = p_new_bed_id;

                    -- Thông báo thành công
                    SET p_status_message = CONCAT('Thành công: Đã chuyển bệnh nhân sang ', v_dept_name, '.');
                END IF;
            END IF;
        END IF;
    END IF;
END //

DELIMITER ;

-- bản Kiểm thử (Test Cases)

-- 1. Kịch bản Thành công: Chuyển Bệnh nhân 1 (Từ Ngoại sang Nội, Nội đang có giường 201 trống)
CALL TransferPatientBed(1, 2, @new_bed1, @msg1);
SELECT @new_bed1 AS New_Bed, @msg1 AS Status;
-- Kết quả: Thành công. Bệnh nhân 1 có giường mới là 201.

-- 2. Kịch bản Bẫy Overbooking (Hết giường): Chuyển Bệnh nhân 1 vào Khoa ICU (Khoa 3)
-- (Khoa 3 chỉ có giường 301, nhưng đã bị Bệnh nhân 2 nằm nên hết giường trống)
CALL TransferPatientBed(1, 3, @new_bed2, @msg2);
SELECT @new_bed2 AS New_Bed, @msg2 AS Status;
-- Kết quả: Từ chối: Khoa Khoa ICU đã hết giường trống.

-- 3. Kịch bản Bẫy xuất viện: Thử chuyển giường cho Bệnh nhân 2 
-- (Bệnh nhân 2 có lịch khám mã 105 đang ở trạng thái 'Completed')
CALL TransferPatientBed(2, 1, @new_bed3, @msg3);
SELECT @new_bed3 AS New_Bed, @msg3 AS Status;
-- Kết quả: Lỗi: Hủy giao dịch. Bệnh nhân đã làm thủ tục xuất viện.

-- 4. Kịch bản Invalid Dept: Chuyển vào Khoa số 99 (Không tồn tại)
CALL TransferPatientBed(1, 99, @new_bed4, @msg4);
SELECT @new_bed4 AS New_Bed, @msg4 AS Status;
-- Kết quả: Lỗi: Mã khoa chuyển đến không tồn tại.