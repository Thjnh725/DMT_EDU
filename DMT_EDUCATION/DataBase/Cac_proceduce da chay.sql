USE DMT_EDUCATION_SYSTEM
GO
--Tạo báo cáo
CREATE OR ALTER PROCEDURE sp_GetSystemOverview
AS
BEGIN
    SET NOCOUNT ON;
    
    SELECT 
        'System Statistics' AS report_type,
        (SELECT COUNT(*) FROM USERS WHERE STATUS = 1) AS total_active_users,
        (SELECT COUNT(*) FROM STUDENTS) AS total_students,
        (SELECT COUNT(*) FROM TEACHERS) AS total_teachers,
        (SELECT COUNT(*) FROM CLASSES WHERE STATUS = 'ACTIVE') AS active_classes,
        (SELECT COUNT(*) FROM ENROLLMENTS WHERE STATUS = 'ACTIVE') AS active_enrollments,
        (SELECT SUM(TOTAL_FEE) FROM ENROLLMENTS  WHERE YEAR(ENROLLMENT_DATE) = YEAR(GETDATE())) AS revenue_this_year,
        (SELECT SUM(TOTAL_FEE) FROM ENROLLMENTS WHERE  YEAR(ENROLLMENT_DATE) = YEAR(GETDATE()) AND MONTH(ENROLLMENT_DATE) = MONTH(GETDATE())) AS revenue_this_month;
END
GO

EXEC sp_GetSystemOverview;

--Thêm học sinh
CREATE OR ALTER PROCEDURE sp_RegisterStudent
    @email VARCHAR(255),
    @password_hash VARCHAR(255),
    @full_name NVARCHAR(255),
    @phone VARCHAR(20),
    @address NVARCHAR(MAX),
    @birth_date DATE,
    @school_level VARCHAR(50),
    @parent_name NVARCHAR(255),
    @parent_phone VARCHAR(20),
    @parent_email VARCHAR(255) = NULL,
    @student_id INT OUTPUT,
    @student_code VARCHAR(50) OUTPUT,
    @error_message NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @user_id INT;
    DECLARE @year VARCHAR(4) = YEAR(GETDATE());
    DECLARE @max_code INT;
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Tạo USER trước
        DECLARE @user_error NVARCHAR(500);
        EXEC sp_CreateUser 
            @role_id = 4, -- STUDENT role
            @email = @email,
            @password_hash = @password_hash,
            @full_name = @full_name,
            @phone = @phone,
            @address = @address,
            @birth_date = @birth_date,
            @user_id = @user_id OUTPUT,
            @error_message = @user_error OUTPUT;
        
        IF @user_id IS NULL
        BEGIN
            SET @error_message = @user_error;
            ROLLBACK TRANSACTION;
            RETURN -1;
        END
        
        -- Generate student code: HS2025001, HS2025002...
        SELECT @max_code = ISNULL(MAX(CAST(RIGHT(STUDENT_CODE, 3) AS INT)), 0)
        FROM STUDENTS
        WHERE STUDENT_CODE LIKE 'HS' + @year + '%';
        
        SET @student_code = 'HS' + @year + RIGHT('000' + CAST(@max_code + 1 AS VARCHAR), 3);
        
        -- Insert student
        INSERT INTO STUDENTS (USER_ID, STUDENT_CODE, SCHOOL_LEVEL, PARENT_NAME, PARENT_PHONE, PARENT_EMAIL)
        VALUES (@user_id, @student_code, @school_level, @parent_name, @parent_phone, @parent_email);
        
        SET @student_id = SCOPE_IDENTITY();
        SET @error_message = N'Đăng ký học sinh thành công';
        
        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        
        SET @error_message = ERROR_MESSAGE();
        RETURN -99;
    END CATCH
END
GO


DECLARE 
    @student_id INT,
    @student_code VARCHAR(50),
    @msg NVARCHAR(500),
    @return_code INT;

EXEC @return_code = sp_RegisterStudent
    @email = 'test_student@school.com',
    @password_hash = 'abc123hash',
    @full_name = N'Nguyễn Văn A',
    @phone = '0909123456',
    @address = N'123 Lê Lợi, HCM',
    @birth_date = '2012-04-15',
    @school_level = 'Grade 6',
    @parent_name = N'Nguyễn Văn B',
    @parent_phone = '0911222333',
    @parent_email = 'parent@example.com',
    @student_id = @student_id OUTPUT,
    @student_code = @student_code OUTPUT,
    @error_message = @msg OUTPUT;

SELECT @return_code AS ReturnCode, @student_id AS StudentID, @student_code AS StudentCode, @msg AS Message;

CREATE OR ALTER PROCEDURE sp_EnrollStudent
    @class_id INT,
    @student_id INT,
    @total_fee DECIMAL(12,2),
    @discount_percent DECIMAL(5,2) = 0,
    @notes NVARCHAR(MAX) = NULL,
    @enrollment_id INT OUTPUT,
    @error_message NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @current_students INT;
    DECLARE @capacity INT;
    DECLARE @class_status VARCHAR(20);
    DECLARE @final_fee DECIMAL(12,2);
    
    BEGIN TRY
        BEGIN TRANSACTION;
        
        -- Check class tồn tại và lấy thông tin
        SELECT @current_students = CURRENT_STUDENTS, 
               @capacity = CAPACITY,
               @class_status = STATUS
        FROM CLASSES
        WHERE ID = @class_id;
        
        IF @current_students IS NULL
        BEGIN
            SET @error_message = N'Lớp học không tồn tại';
            ROLLBACK TRANSACTION;
            RETURN -1;
        END
        
        -- Kiểm tra trạng thái lớp
        IF @class_status NOT IN ('PLANNING', 'ACTIVE')
        BEGIN
            SET @error_message = N'Lớp học đã kết thúc hoặc bị hủy';
            ROLLBACK TRANSACTION;
            RETURN -2;
        END
        
        -- Kiểm tra sức chứa
        IF @current_students >= @capacity
        BEGIN
            SET @error_message = N'Lớp học đã đầy';
            ROLLBACK TRANSACTION;
            RETURN -3;
        END
        
        -- Kiểm tra student đã đăng ký chưa
        IF EXISTS (SELECT 1 FROM ENROLLMENTS 
                   WHERE CLASS_ID = @class_id 
                   AND STUDENT_ID = @student_id
                   AND STATUS IN ('ACTIVE', 'COMPLETED'))
        BEGIN
            SET @error_message = N'Học sinh đã đăng ký lớp này';
            ROLLBACK TRANSACTION;
            RETURN -4;
        END
        
        -- Tính học phí sau giảm giá
        SET @final_fee = @total_fee * (1 - @discount_percent / 100.0);
        
        -- Insert enrollment
        INSERT INTO ENROLLMENTS (CLASS_ID, STUDENT_ID, TOTAL_FEE, DISCOUNT_PERCENT, NOTES, PAYMENT_STATUS)
        VALUES (@class_id, @student_id, @final_fee, @discount_percent, @notes, 'PENDING');
        
        SET @enrollment_id = SCOPE_IDENTITY();
        
        -- Cập nhật số học sinh trong lớp
        UPDATE CLASSES
        SET CURRENT_STUDENTS = CURRENT_STUDENTS + 1
        WHERE ID = @class_id;
        
        -- Log activity
        INSERT INTO ACTIVITY_LOGS (USER_ID, ACTION, ENTITY_TYPE, ENTITY_ID, DETAILS)
        SELECT USER_ID, 'ENROLL_CLASS', 'ENROLLMENT', @enrollment_id,
               CONCAT('Student enrolled in class_id: ', @class_id)
        FROM STUDENTS WHERE ID = @student_id;
        
        SET @error_message = N'Đăng ký lớp học thành công';
        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        
        SET @error_message = ERROR_MESSAGE();
        RETURN -99;
    END CATCH
END
GO


DECLARE 
    @enrollment_id INT,
    @msg NVARCHAR(500),
    @return_code INT;

EXEC @return_code = sp_EnrollStudent
    @class_id = 1,
    @student_id = 11,
    @total_fee = 3000000,
    @discount_percent = 10,
    @notes = N'Ghi chú test',
    @enrollment_id = @enrollment_id OUTPUT,
    @error_message = @msg OUTPUT;

SELECT 
    @return_code AS ReturnCode,
    @enrollment_id AS EnrollmentID,
    @msg AS Message;

--Backup

USE DMT_EDUCATION_SYSTEM;
GO

ALTER PROCEDURE sp_BackupDatabase
    @backup_path NVARCHAR(500),
    @backup_type VARCHAR(20), -- Nhận vào: 'FULL', 'DIFF', hoặc 'LOG'
    @error_message NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @db_name NVARCHAR(100) = DB_NAME();
    DECLARE @sql NVARCHAR(MAX);
    
    BEGIN TRY
        -- 1. Xử lý Logic tạo câu lệnh SQL dựa trên Type
        IF @backup_type = 'FULL'
        BEGIN
            -- Backup đầy đủ
            SET @sql = 'BACKUP DATABASE [' + @db_name + '] TO DISK = ''' + @backup_path + ''' WITH FORMAT, INIT, NAME = ''Full Backup'';';
        END
        ELSE IF @backup_type = 'DIFF'
        BEGIN
            -- Backup những gì thay đổi so với lần Full gần nhất
            SET @sql = 'BACKUP DATABASE [' + @db_name + '] TO DISK = ''' + @backup_path + ''' WITH DIFFERENTIAL, INIT, NAME = ''Diff Backup'';';
        END
        ELSE IF @backup_type = 'LOG'
        BEGIN
            -- Backup Nhật ký giao dịch
            SET @sql = 'BACKUP LOG [' + @db_name + '] TO DISK = ''' + @backup_path + ''' WITH INIT, NAME = ''Log Backup'';';
        END
        ELSE
        BEGIN
            SET @error_message = N'Loại backup không hợp lệ!';
            RETURN -1;
        END

        -- 2. Thực thi lệnh
        EXEC (@sql);

        -- 3. Ghi log lịch sử
        INSERT INTO BACKUP_HISTORY (BACKUP_NAME, BACKUP_PATH, BACKUP_TYPE, STATUS, STARTED_AT, COMPLETED_AT)
        VALUES (
            RIGHT(@backup_path, CHARINDEX('\', REVERSE(@backup_path)) - 1), -- Lấy tên file
            @backup_path, 
            @backup_type, 
            'COMPLETED', GETDATE(), GETDATE()
        );

        SET @error_message = N'Backup ' + @backup_type + N' thành công';
    END TRY
    BEGIN CATCH
        SET @error_message = ERROR_MESSAGE();
    END CATCH
END
GO


DECLARE @msg NVARCHAR(500), @return int;

EXEC @return = sp_BackupDatabase
    @backup_path = 'D:\Nguyen_Ngoc_Thinh\HQTCSDL\DB_DMT-Education-System\Full.bak',
    @backup_type = 'LOG',
    @error_message = @msg OUTPUT;

SELECT @return, @msg;



-- =============================================
-- 1. THỦ TỤC THÊM LỚP HỌC MỚI
-- =============================================
CREATE OR ALTER PROCEDURE sp_CreateClass
    @CourseId INT,
    @Name NVARCHAR(255),
    @TeacherId INT,
    @Capacity INT,
    @StartDate DATE,
    @EndDate DATE,
    @ScheduleDays VARCHAR(50), -- VD: "MONDAY,WEDNESDAY"
    @ScheduleTime VARCHAR(20), -- VD: "18:00-20:00"
    @Classroom NVARCHAR(50),
    @Message NVARCHAR(500) OUTPUT -- Trả về thông báo lỗi/thành công
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        BEGIN TRANSACTION;

        -- 1. Validate dữ liệu
        IF @StartDate >= @EndDate
        BEGIN
            SET @Message = N'Lỗi: Ngày kết thúc phải sau ngày bắt đầu!';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        IF @Capacity <= 0
        BEGIN
            SET @Message = N'Lỗi: Sĩ số lớp phải lớn hơn 0!';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- 2. Tự sinh Mã lớp (CODE) nếu cần
        -- Format: COURSECODE + Năm + Random 3 số
        DECLARE @CourseCode VARCHAR(50);
        SELECT @CourseCode = CODE FROM COURSES WHERE ID = @CourseId;
        
        DECLARE @ClassCode VARCHAR(50);
        SET @ClassCode = @CourseCode + '-' + CAST(YEAR(GETDATE()) AS VARCHAR) + '-' + CAST(ABS(CHECKSUM(NEWID())) % 1000 AS VARCHAR);

        -- 3. Insert dữ liệu
        INSERT INTO CLASSES (COURSE_ID, CODE, NAME, TEACHER_ID, CAPACITY, CURRENT_STUDENTS, START_DATE, END_DATE, SCHEDULE_DAYS, SCHEDULE_TIME, CLASSROOM, STATUS)
        VALUES (@CourseId, @ClassCode, @Name, @TeacherId, @Capacity, 0, @StartDate, @EndDate, @ScheduleDays, @ScheduleTime, @Classroom, 'PLANNING');

        COMMIT TRANSACTION;
        SET @Message = N'Thêm lớp học thành công! Mã lớp: ' + @ClassCode;
    END TRY
    BEGIN CATCH
        ROLLBACK TRANSACTION;
        SET @Message = N'Lỗi hệ thống: ' + ERROR_MESSAGE();
    END CATCH
END
GO

DECLARE @msg NVARCHAR(500);

EXEC sp_CreateClass
    @CourseId = 1,
    @Name = N'Lớp Lập Trình C# Buổi Tối',
    @TeacherId = 2,
    @Capacity = 30,
    @StartDate = '2025-12-05',
    @EndDate = '2026-01-15',
    @ScheduleDays = 'MONDAY,WEDNESDAY',
    @ScheduleTime = '18:00-20:00',
    @Classroom = N'PHÒNG 101',
    @Message = @msg OUTPUT;

SELECT @msg AS ThongBao;


-- =============================================
-- 2. THỦ TỤC CẬP NHẬT LỚP HỌC
-- =============================================
CREATE OR ALTER PROCEDURE sp_UpdateClass
    @ClassId INT,
    @Name NVARCHAR(255),
    @TeacherId INT,
    @Capacity INT,
    @Classroom NVARCHAR(50),
    @Status VARCHAR(20),
    @Message NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @CurrentStudents INT;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- Lấy số học sinh hiện tại
        SELECT @CurrentStudents = CURRENT_STUDENTS FROM CLASSES WHERE ID = @ClassId;

        -- 1. Validate Logic: Không được giảm sĩ số thấp hơn số đang học
        IF @Capacity < @CurrentStudents
        BEGIN
            SET @Message = N'Lỗi: Không thể giảm sĩ số xuống ' + CAST(@Capacity AS NVARCHAR) + N' vì đang có ' + CAST(@CurrentStudents AS NVARCHAR) + N' học sinh!';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- 2. Update
        UPDATE CLASSES
        SET NAME = @Name,
            TEACHER_ID = @TeacherId,
            CAPACITY = @Capacity,
            CLASSROOM = @Classroom,
            STATUS = @Status
        WHERE ID = @ClassId;

        COMMIT TRANSACTION;
        SET @Message = N'Cập nhật lớp học thành công!';
    END TRY
    BEGIN CATCH
        ROLLBACK TRANSACTION;
        SET @Message = N'Lỗi hệ thống: ' + ERROR_MESSAGE();
    END CATCH
END
GO

DECLARE @msg NVARCHAR(500);

EXEC sp_UpdateClass
    @ClassId = 5,                       -- ID lớp muốn cập nhật
    @Name = N'Lớp Java Nâng Cao',       -- Tên mới
    @TeacherId = 3,                     -- Giáo viên phụ trách
    @Capacity = 40,                     -- Sĩ số mới
    @Classroom = N'P.205',              -- Phòng mới
    @Status = 'OPENING',                -- Trạng thái mới
    @Message = @msg OUTPUT;

SELECT @msg AS ThongBao;


-- =============================================
-- 3. THỦ TỤC XÓA LỚP HỌC (AN TOÀN)
-- =============================================
CREATE OR ALTER PROCEDURE sp_DeleteClass
    @ClassId INT,
    @Message NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @StudentCount INT;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- 1. Kiểm tra có học sinh không
        SELECT @StudentCount = COUNT(*) FROM ENROLLMENTS WHERE CLASS_ID = @ClassId;

        IF @StudentCount > 0
        BEGIN
            SET @Message = N'Lỗi: Không thể xóa lớp này vì đang có ' + CAST(@StudentCount AS NVARCHAR) + N' học sinh đăng ký. Hãy hủy lớp hoặc chuyển học sinh đi trước.';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- 2. Xóa các buổi học (Session) liên quan trước (Do ràng buộc khóa ngoại)
        DELETE FROM CLASS_SESSIONS WHERE CLASS_ID = @ClassId;

        -- 3. Xóa lớp
        DELETE FROM CLASSES WHERE ID = @ClassId;

        COMMIT TRANSACTION;
        SET @Message = N'Xóa lớp học thành công!';
    END TRY
    BEGIN CATCH
        ROLLBACK TRANSACTION;
        SET @Message = N'Lỗi hệ thống: ' + ERROR_MESSAGE();
    END CATCH
END
GO

DECLARE @msg NVARCHAR(500);

EXEC sp_DeleteClass
    @ClassId = 7,       
    @Message = @msg OUTPUT;

SELECT @msg AS ThongBao;



-- =================================================================
-- PHẦN A: 3 FUNCTIONS (HÀM TÍNH TOÁN)
-- =================================================================

-- 1. Hàm tính điểm trung bình (GPA)
CREATE OR ALTER FUNCTION fn_GetStudentGPA(@StudentId INT)
RETURNS DECIMAL(4,2)
AS
BEGIN
    DECLARE @GPA DECIMAL(4,2);
    SELECT @GPA = AVG(SCORE) FROM SUBMISSIONS 
    WHERE STUDENT_ID = @StudentId AND STATUS = 'GRADED';
    RETURN ISNULL(@GPA, 0);
END
GO


SELECT dbo.fn_GetStudentGPA(2) AS GPA;

-- 2. Hàm tính tổng tiền còn nợ (Debt) - Đã có
CREATE OR ALTER FUNCTION fn_GetStudentDebt(@StudentId INT)
RETURNS DECIMAL(18,2)
AS
BEGIN
    DECLARE @Debt DECIMAL(18,2);
    SELECT @Debt = SUM(TOTAL_FEE - PAID_AMOUNT)
    FROM ENROLLMENTS
    WHERE STUDENT_ID = @StudentId AND STATUS = 'ACTIVE';
    RETURN ISNULL(@Debt, 0);
END
GO

SELECT dbo.fn_GetStudentDebt(3) AS Debt;

-- 3.  Hàm tính tỷ lệ chuyên cần (%)
-- Mục đích: Dùng để xem học sinh đi học có chăm chỉ không
CREATE OR ALTER FUNCTION fn_GetAttendanceRate(@StudentId INT, @ClassId INT)
RETURNS DECIMAL(5,2)
AS
BEGIN
    DECLARE @TotalSessions INT;
    DECLARE @PresentCount INT;
    DECLARE @Rate DECIMAL(5,2) = 0;

    -- Đếm tổng số buổi đã điểm danh của lớp
    SELECT @TotalSessions = COUNT(DISTINCT SESSION_ID) 
    FROM ATTENDANCE a
    JOIN ENROLLMENTS e ON a.ENROLLMENT_ID = e.ID
    WHERE e.CLASS_ID = @ClassId;

    -- Đếm số buổi có mặt của học sinh
    SELECT @PresentCount = COUNT(*) 
    FROM ATTENDANCE a
    JOIN ENROLLMENTS e ON a.ENROLLMENT_ID = e.ID
    WHERE e.STUDENT_ID = @StudentId AND e.CLASS_ID = @ClassId AND a.STATUS = 'PRESENT';

    IF @TotalSessions > 0
        SET @Rate = CAST(@PresentCount AS DECIMAL(18,2)) / @TotalSessions * 100;

    RETURN @Rate;
END
GO

SELECT dbo.fn_GetAttendanceRate(1, 1) AS AttendanceRate;

USE DMT_EDUCATION_SYSTEM;
GO

-- =================================================================
-- FUNCTION 5: TÍNH TIẾN ĐỘ LỚP HỌC (%)
-- Mục đích: Hiển thị thanh Progress Bar trên thẻ lớp học
-- =================================================================
CREATE OR ALTER FUNCTION fn_GetClassProgress(@ClassId INT)
RETURNS INT
AS
BEGIN
    DECLARE @Start DATE, @End DATE;
    SELECT @Start = START_DATE, @End = END_DATE FROM CLASSES WHERE ID = @ClassId;
    
    -- Nếu chưa có ngày thì trả về 0
    IF @Start IS NULL OR @End IS NULL RETURN 0;

    DECLARE @TotalDays INT = DATEDIFF(DAY, @Start, @End);
    DECLARE @PassedDays INT = DATEDIFF(DAY, @Start, GETDATE());

    -- Xử lý các trường hợp đặc biệt
    IF @TotalDays <= 0 RETURN 100;      -- Lỗi ngày (coi như xong)
    IF @PassedDays < 0 RETURN 0;        -- Chưa bắt đầu
    IF @PassedDays > @TotalDays RETURN 100; -- Đã kết thúc

    RETURN (@PassedDays * 100) / @TotalDays;
END
GO

SELECT dbo.fn_GetClassProgress(1) as Progress;

-- =================================================================
-- FUNCTION 6: TÍNH TỶ LỆ CHUYÊN CẦN CỦA LỚP (%)
-- Mục đích: Xem lớp nào đi học đầy đủ, lớp nào hay vắng
-- =================================================================
CREATE OR ALTER FUNCTION fn_GetClassAttendanceRate(@ClassId INT)
RETURNS DECIMAL(5,1)
AS
BEGIN
    DECLARE @TotalRecords INT;
    DECLARE @PresentRecords INT;
    DECLARE @Rate DECIMAL(5,1) = 0;

    -- Đếm tổng số lượt đã điểm danh của lớp này (Tất cả học sinh * Số buổi)
    SELECT @TotalRecords = COUNT(*) 
    FROM ATTENDANCE a
    JOIN ENROLLMENTS e ON a.ENROLLMENT_ID = e.ID
    WHERE e.CLASS_ID = @ClassId;

    -- Đếm tổng số lượt CÓ MẶT (PRESENT)
    SELECT @PresentRecords = COUNT(*) 
    FROM ATTENDANCE a
    JOIN ENROLLMENTS e ON a.ENROLLMENT_ID = e.ID
    WHERE e.CLASS_ID = @ClassId AND a.STATUS = 'PRESENT';

    -- Tính phần trăm
    IF @TotalRecords > 0
        SET @Rate = CAST(@PresentRecords AS DECIMAL(18,2)) / @TotalRecords * 100;

    RETURN @Rate;
END
GO

SELECT dbo.fn_GetClassAttendanceRate(1) AS AttendanceRate;

USE DMT_EDUCATION_SYSTEM;
GO

-- =================================================================
-- FUNCTION 7: TÍNH TỔNG CÔNG NỢ TOÀN HỆ THỐNG
-- Mục đích: Hiển thị cảnh báo tài chính trên Dashboard
-- =================================================================
CREATE OR ALTER FUNCTION fn_GetTotalSystemDebt()
RETURNS DECIMAL(18, 2)
AS
BEGIN
    DECLARE @TotalDebt DECIMAL(18, 2);

    -- Tính tổng (Học phí phải đóng - Đã đóng) của các lớp đang học
    SELECT @TotalDebt = SUM(TOTAL_FEE - PAID_AMOUNT)
    FROM ENROLLMENTS
    WHERE STATUS = 'ACTIVE';

    RETURN ISNULL(@TotalDebt, 0);
END
GO

SELECT dbo.fn_GetTotalSystemDebt() AS TotalDebt;

-- =================================================================
-- FUNCTION 8: LẤY TOP LỚP HỌC ĐÔNG HỌC SINH NHẤT
-- Mục đích: Hiển thị bảng xếp hạng "Lớp Hot" trên Dashboard
-- =================================================================
CREATE OR ALTER FUNCTION fn_GetTopPopularClasses(@TopN INT)
RETURNS TABLE
AS
RETURN
(
    SELECT TOP(@TopN)
        c.CODE,
        c.NAME,
        u.FULL_NAME AS TeacherName,
        c.CURRENT_STUDENTS,
        c.CAPACITY,
        -- Tính % lấp đầy
        CAST(c.CURRENT_STUDENTS AS DECIMAL(5,2)) / c.CAPACITY * 100 AS FillRate
    FROM CLASSES c
    JOIN TEACHERS t ON c.TEACHER_ID = t.ID
    JOIN USERS u ON t.USER_ID = u.ID
    WHERE c.STATUS = 'ACTIVE'
    ORDER BY c.CURRENT_STUDENTS DESC
);
GO

SELECT * FROM dbo.fn_GetTopPopularClasses(3);

-- =================================================================
-- PHẦN B: 3 TRIGGERS (TỰ ĐỘNG HÓA)
-- =================================================================

-- 1. Trigger cập nhật sĩ số lớp - Đã có
CREATE OR ALTER TRIGGER trg_AutoUpdateClassCount
ON ENROLLMENTS
AFTER INSERT, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT * FROM inserted)
        UPDATE c SET c.CURRENT_STUDENTS = (SELECT COUNT(*) FROM ENROLLMENTS WHERE CLASS_ID = c.ID AND STATUS = 'ACTIVE')
        FROM CLASSES c JOIN inserted i ON c.ID = i.CLASS_ID;

    IF EXISTS (SELECT * FROM deleted)
        UPDATE c SET c.CURRENT_STUDENTS = (SELECT COUNT(*) FROM ENROLLMENTS WHERE CLASS_ID = c.ID AND STATUS = 'ACTIVE')
        FROM CLASSES c JOIN deleted d ON c.ID = d.CLASS_ID;
END
GO

-- Trigger tự động cập nhật trạng thái đóng tiền (Payment Status)
-- Mục đích: Khi thêm dòng vào bảng PAYMENTS -> Tự cộng dồn tiền -> Tự set trạng thái PAID/PARTIAL bên Enrollment
CREATE OR ALTER TRIGGER trg_AutoUpdatePaymentStatus
ON PAYMENTS
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @EnrollmentId INT;
    DECLARE @Amount DECIMAL(18,2);

    SELECT @EnrollmentId = ENROLLMENT_ID, @Amount = AMOUNT FROM inserted;

    -- 1. Cộng dồn số tiền đã đóng
    UPDATE ENROLLMENTS
    SET PAID_AMOUNT = ISNULL(PAID_AMOUNT, 0) + @Amount
    WHERE ID = @EnrollmentId;

    -- 2. Kiểm tra nếu đóng đủ thì đổi trạng thái
    UPDATE ENROLLMENTS
    SET PAYMENT_STATUS = CASE 
                            WHEN PAID_AMOUNT >= TOTAL_FEE THEN 'PAID'
                            ELSE 'PARTIAL'
                         END
    WHERE ID = @EnrollmentId;
END
GO

-- Trigger ghi Log khi sửa điểm số (Audit Log)
-- Mục đích: Chống gian lận điểm. Nếu ai đó sửa điểm trong bảng GRADES, hệ thống sẽ lưu lại bằng chứng.
-- Trước tiên tạo bảng Log:
IF OBJECT_ID('GRADE_HISTORY_LOG', 'U') IS NULL
BEGIN
    CREATE TABLE GRADE_HISTORY_LOG (
        ID INT IDENTITY(1,1) PRIMARY KEY,
        GRADE_ID INT,
        OLD_SCORE DECIMAL(6,2),
        NEW_SCORE DECIMAL(6,2),
        CHANGED_AT DATETIME DEFAULT GETDATE(),
        CHANGED_BY NVARCHAR(100) -- Lưu user thực hiện (nếu có)
    );
END
GO

CREATE OR ALTER TRIGGER trg_AuditGradeChanges
ON GRADES
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    -- Chỉ ghi log nếu cột SCORE bị thay đổi
    IF UPDATE(SCORE)
    BEGIN
        INSERT INTO GRADE_HISTORY_LOG (GRADE_ID, OLD_SCORE, NEW_SCORE)
        SELECT d.ID, d.SCORE, i.SCORE
        FROM deleted d
        JOIN inserted i ON d.ID = i.ID
        WHERE d.SCORE <> i.SCORE; -- Chỉ log khi điểm thực sự khác nhau
    END
END
GO

-- =================================================================
-- PHẦN C: 3 CURSORS (XỬ LÝ HÀNG LOẠT)
-- =================================================================

--  Cursor Gửi thông báo nhắc nợ học phí (Tuition Reminder)
-- Mục đích: Duyệt qua tất cả học sinh, ai còn nợ tiền thì tạo 1 dòng thông báo
CREATE OR ALTER PROCEDURE sp_SendTuitionReminders
    @Message NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @UserID INT;
    DECLARE @StudentName NVARCHAR(100);
    DECLARE @DebtAmount DECIMAL(18,2);
    DECLARE @Count INT = 0;

    -- A. KHAI BÁO CURSOR: Lấy danh sách UserID và số tiền nợ của những ai đang nợ > 0
    DECLARE debt_cursor CURSOR FOR 
    SELECT u.ID, u.FULL_NAME, (e.TOTAL_FEE - e.PAID_AMOUNT)
    FROM ENROLLMENTS e
    JOIN STUDENTS s ON e.STUDENT_ID = s.ID
    JOIN USERS u ON s.USER_ID = u.ID
    WHERE e.STATUS = 'ACTIVE' AND (e.TOTAL_FEE - e.PAID_AMOUNT) > 0;

    OPEN debt_cursor;
    FETCH NEXT FROM debt_cursor INTO @UserID, @StudentName, @DebtAmount;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        -- B. XỬ LÝ TỪNG DÒNG: Thêm vào bảng NOTIFICATIONS
        INSERT INTO NOTIFICATIONS (USER_ID, TITLE, MESSAGE, TYPE, IS_READ, CREATED_AT)
        VALUES (
            @UserID, 
            N'Nhắc nhở học phí', 
            N'Chào ' + @StudentName + N', bạn còn nợ học phí: ' + FORMAT(@DebtAmount, 'N0') + N' VNĐ. Vui lòng đóng sớm.',
            'WARNING', 
            0, 
            GETDATE()
        );

        SET @Count = @Count + 1;
        FETCH NEXT FROM debt_cursor INTO @UserID, @StudentName, @DebtAmount;
    END;

    CLOSE debt_cursor;
    DEALLOCATE debt_cursor;

    SET @Message = N'Đã gửi thông báo nhắc nợ cho ' + CAST(@Count AS NVARCHAR) + N' học viên.';
END
GO

-- 3. [MỚI] Cursor Cảnh báo học vụ (Low Attendance Warning)
-- Mục đích: Duyệt qua các lớp, tìm học sinh nghỉ học quá nhiều (Tỷ lệ < 50%) để cảnh báo
CREATE OR ALTER PROCEDURE sp_CheckLowAttendance
    @Message NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @StudentID INT;
    DECLARE @ClassID INT;
    DECLARE @Rate DECIMAL(5,2);
    DECLARE @Count INT = 0;

    -- A. KHAI BÁO CURSOR: Lấy tất cả enrollment đang học
    DECLARE attend_cursor CURSOR FOR 
    SELECT STUDENT_ID, CLASS_ID FROM ENROLLMENTS WHERE STATUS = 'ACTIVE';

    OPEN attend_cursor;
    FETCH NEXT FROM attend_cursor INTO @StudentID, @ClassID;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        -- B. GỌI HÀM TÍNH TỶ LỆ CHUYÊN CẦN
        SET @Rate = dbo.fn_GetAttendanceRate(@StudentID, @ClassID);

        -- C. KIỂM TRA ĐIỀU KIỆN (Dưới 50% là cảnh báo)
        IF @Rate < 50 AND @Rate > 0 -- >0 để tránh cảnh báo người chưa học buổi nào
        BEGIN
            -- Lấy UserID để gửi thông báo
            DECLARE @UID INT;
            SELECT @UID = USER_ID FROM STUDENTS WHERE ID = @StudentID;

            INSERT INTO NOTIFICATIONS (USER_ID, TITLE, MESSAGE, TYPE, IS_READ, CREATED_AT)
            VALUES (@UID, N'Cảnh báo học vụ', N'Tỷ lệ chuyên cần của bạn quá thấp (' + CAST(@Rate AS NVARCHAR) + N'%). Bạn có nguy cơ bị cấm thi.', 'ERROR', 0, GETDATE());
            
            SET @Count = @Count + 1;
        END

        FETCH NEXT FROM attend_cursor INTO @StudentID, @ClassID;
    END;

    CLOSE attend_cursor;
    DEALLOCATE attend_cursor;

    SET @Message = N'Đã quét xong hệ thống. Phát hiện ' + CAST(@Count AS NVARCHAR) + N' trường hợp vắng học nhiều.';
END
GO