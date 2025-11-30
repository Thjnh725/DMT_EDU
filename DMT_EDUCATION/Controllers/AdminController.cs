using DMT_EDUCATION.Models;
using System;
using System.Collections.Generic;
using System.Data.Entity;
using System.Data.Entity.Core.Objects;
using System.IO;
using System.Linq;
using System.Web;
using System.Web.Mvc;

namespace DMT_EDUCATION.Controllers
{
    public class AdminController : Controller
    {
        // GET: Admin

        private DMT_EDUCATION_SYSTEMEntities db = new DMT_EDUCATION_SYSTEMEntities();

        public ActionResult Dashboard()
        {
            // Kiểm tra quyền Admin
            if (Session["UserRole"] == null || (int)Session["UserRole"] != 1) return RedirectToAction("Login", "Account");

            // =========================================================
            // 1. GỌI STORED PROCEDURE: sp_GetSystemOverview
            // =========================================================
            // Hàm này trả về 1 dòng chứa tất cả số liệu tổng quan
            // Vì nó trả về List, ta dùng .FirstOrDefault() để lấy dòng đầu tiên
            var report = db.sp_GetSystemOverview().FirstOrDefault();

            if (report != null)
            {
                // Gán dữ liệu từ SP vào ViewBag để hiển thị
                ViewBag.TotalStudents = report.total_students;
                ViewBag.TotalTeachers = report.total_teachers;

                // Trong SP bạn chưa đếm Course, nên ta vẫn dùng LINQ cho cái này
                // Hoặc bạn có thể sửa SP thêm dòng đếm Course vào
                ViewBag.TotalCourses = db.COURSES.Count();

                // SP trả về 'revenue_this_month', ta lấy hiển thị ra card Doanh thu
                ViewBag.TotalRevenue = report.revenue_this_month ?? 0;

                // Bonus: Lấy doanh thu cả năm
                ViewBag.YearlyRevenue = report.revenue_this_year ?? 0;
            }

            // =========================================================
            // 2. BIỂU ĐỒ DOANH THU 
            // =========================================================
            var currentYear = DateTime.Now.Year;

            // Lấy tất cả payment của năm nay
            var paymentsThisYear = db.PAYMENTS
                .Where(p => p.PAYMENT_DATE.Value.Year == currentYear && p.STATUS == "COMPLETED")
                .Select(p => new { p.PAYMENT_DATE.Value.Month, p.AMOUNT })
                .ToList();

            var revenueData = new decimal[12];
            for (int i = 1; i <= 12; i++)
            {
                // Tính tổng theo từng tháng
                revenueData[i - 1] = paymentsThisYear
                    .Where(p => p.Month == i)
                    .Sum(p => (decimal?)p.AMOUNT) ?? 0;
            }
            ViewBag.RevenueChartData = Newtonsoft.Json.JsonConvert.SerializeObject(revenueData);

            decimal totalDebt = db.Database.SqlQuery<decimal>("SELECT dbo.fn_GetTotalSystemDebt()").FirstOrDefault();
            ViewBag.TotalDebt = totalDebt;

            // 2. Gọi Function 8: Lấy Top 5 lớp đông nhất (Table-Valued)
            // Lưu ý: Map dữ liệu vào class TopClassInfo vừa tạo
            var topClasses = db.Database.SqlQuery<TopClassInfo>("SELECT * FROM dbo.fn_GetTopPopularClasses(5)").ToList();

            // Gán vào ViewBag để View dùng
            ViewBag.TopClasses = topClasses;

            // -------------------------

            // Return View cũ (Giữ nguyên Model recentActivities)
            var recent = db.ENROLLMENTS.Include("STUDENTS.USERS").Include("CLASSES")
                           .OrderByDescending(e => e.ENROLLMENT_DATE).Take(5).ToList();
            return View(recent);
        }

        // GET: Admin/Students
        public ActionResult Students(string search = "", string status = "all", string level = "all")
        {
            if (Session["UserRole"] == null || (int)Session["UserRole"] != 1) return RedirectToAction("Login", "Account");

            // 1. Query cơ bản
            var query = db.STUDENTS.Include(s => s.USERS).AsQueryable();

            // 2. Bộ lọc (Giữ nguyên logic cũ)
            if (!string.IsNullOrEmpty(search))
            {
                search = search.ToLower();
                query = query.Where(s => s.USERS.FULL_NAME.ToLower().Contains(search) || s.USERS.EMAIL.Contains(search) || s.USERS.PHONE.Contains(search));
            }
            if (status == "active") query = query.Where(s => s.USERS.STATUS == true);
            else if (status == "inactive") query = query.Where(s => s.USERS.STATUS == false);
            if (level != "all") query = query.Where(s => s.SCHOOL_LEVEL == level);

            var students = query.OrderByDescending(s => s.ID).ToList();

            var studentStats = new Dictionary<int, dynamic>();

            foreach (var s in students)
            {
                // Gọi Function 1: Tính GPA
                decimal gpa = db.Database.SqlQuery<decimal>("SELECT dbo.fn_GetStudentGPA({0})", s.ID).FirstOrDefault();

                // Gọi Function 2: Tính Nợ
                decimal debt = db.Database.SqlQuery<decimal>("SELECT dbo.fn_GetStudentDebt({0})", s.ID).FirstOrDefault();

                // Lưu vào Dictionary để truyền sang View
                studentStats.Add(s.ID, new StudentStat { GPA = gpa, Debt = debt });
            }

            ViewBag.StudentStats = studentStats;
            ViewBag.CurrentSearch = search;

            return View(students);
        }

        // GET: Hiển thị form thêm mới
        public ActionResult CreateStudent()
        {
            return View();
        }

        // POST: Xử lý lưu dữ liệu
        [HttpPost]
        public ActionResult CreateStudent(string fullname, string email, string phone, string parentName, string level, string address)
        {
            try
            {
                // Gọi Stored Procedure sp_RegisterStudent
                var outStudentId = new System.Data.Entity.Core.Objects.ObjectParameter("student_id", typeof(int));
                var outStudentCode = new System.Data.Entity.Core.Objects.ObjectParameter("student_code", typeof(string));
                var outError = new System.Data.Entity.Core.Objects.ObjectParameter("error_message", typeof(string));

                // Pass mặc định là 123456
                db.sp_RegisterStudent(
                    email, "123456", fullname, phone, address, DateTime.Now,
                    level, parentName, phone, null,
                    outStudentId, outStudentCode, outError
                );

                string error = outError.Value.ToString();
                if (error.Contains("thành công"))
                {
                    TempData["Success"] = "Thêm học sinh thành công! Mã: " + outStudentCode.Value;
                    return RedirectToAction("Students");
                }
                else
                {
                    ViewBag.Error = error;
                    return View();
                }
            }
            catch (Exception ex)
            {
                ViewBag.Error = "Lỗi: " + ex.Message;
                return View();
            }
        }

        // POST: Xóa học sinh
        public ActionResult DeleteStudent(int id)
        {
            try
            {
                var student = db.STUDENTS.Find(id);
                if (student != null)
                {
                    var user = db.USERS.Find(student.USER_ID);
                    // Xóa cứng hoặc Soft delete tùy bạn. 
                    // Ở đây mình xóa User, nhờ Trigger SQL nó sẽ tự Soft Delete (Status = 0)
                    db.USERS.Remove(user);
                    db.SaveChanges();
                }
                return RedirectToAction("Students");
            }
            catch
            {
                return RedirectToAction("Students"); // Tạm thời bỏ qua lỗi
            }
        }

        // GET: Hiển thị form xếp lớp cho học sinh có ID cụ thể
        public ActionResult Enroll(int id)
        {
            var student = db.STUDENTS.Include("USERS").FirstOrDefault(s => s.ID == id);
            if (student == null) return HttpNotFound();

            // Lấy danh sách lớp đang mở (ACTIVE) để đổ vào Dropdown
            ViewBag.ClassID = new SelectList(db.CLASSES.Where(c => c.STATUS == "ACTIVE"), "ID", "NAME");

            // Mặc định học phí lấy từ khóa học (logic này có thể tùy chỉnh)
            ViewBag.DefaultFee = 3000000;

            return View(student);
        }

        // POST: Xử lý xếp lớp
        [HttpPost]
        public ActionResult Enroll(int studentId, int classId, decimal fee, string notes)
        {
            try
            {
                var outEnrollmentId = new System.Data.Entity.Core.Objects.ObjectParameter("enrollment_id", typeof(int));
                var outError = new System.Data.Entity.Core.Objects.ObjectParameter("error_message", typeof(string));

                // Gọi Procedure sp_EnrollStudent
                db.sp_EnrollStudent(
                    classId,
                    studentId,
                    fee,        // Tổng học phí
                    0,          // Giảm giá % (tạm để 0)
                    notes,      // Ghi chú
                    outEnrollmentId,
                    outError
                );

                string error = outError.Value.ToString();
                if (error.Contains("thành công"))
                {
                    TempData["Success"] = "Xếp lớp thành công!";
                    return RedirectToAction("Students");
                }
                else
                {
                    TempData["Error"] = error; // Ví dụ: "Lớp học đã đầy"
                    return RedirectToAction("Enroll", new { id = studentId });
                }
            }
            catch (Exception ex)
            {
                TempData["Error"] = "Lỗi: " + ex.Message;
                return RedirectToAction("Students");
            }
        }

        // GET: Admin/Classes
        public ActionResult Classes(string search = "", string status = "all", int? courseId = null)
        {
            if (Session["UserRole"] == null || (int)Session["UserRole"] != 1) return RedirectToAction("Login", "Account");

            // 1. Query dữ liệu cơ bản
            var query = db.CLASSES
                          .Include(c => c.COURSES)
                          .Include(c => c.TEACHERS.USERS)
                          .AsQueryable();

            // (Giữ nguyên đoạn code lọc Search/Status/CourseId cũ của bạn ở đây...)
            // ...

            var classes = query.OrderByDescending(c => c.START_DATE).ToList();

            // 2. GỌI SQL FUNCTION
            var dictStats = new Dictionary<int, ClassStats>();

            foreach (var c in classes)
            {
                // Gọi Function 5: Tính tiến độ
                int prog = db.Database.SqlQuery<int>("SELECT dbo.fn_GetClassProgress({0})", c.ID).FirstOrDefault();

                // Gọi Function 6: Tính chuyên cần
                decimal rate = db.Database.SqlQuery<decimal>("SELECT dbo.fn_GetClassAttendanceRate({0})", c.ID).FirstOrDefault();

                // Lưu vào Dictionary dùng class ClassStats (để View đọc được)
                dictStats.Add(c.ID, new ClassStats { Progress = prog, AttendanceRate = rate });
            }

            ViewBag.ClassStats = dictStats; // Truyền sang View

            // (Giữ nguyên phần ViewBag cho Dropdown...)
            return View(classes);
        }

        // GET: Hiển thị form thêm mới
        public ActionResult CreateClass()
        {
            // 1. Chuẩn bị Dropdown Khóa học (Value = ID, Text = NAME)
            ViewBag.COURSE_ID = new SelectList(db.COURSES, "ID", "NAME");

            // 2. Chuẩn bị Dropdown Giáo viên (Kết hợp Mã + Tên)
            var teachers = db.TEACHERS.Include("USERS").Select(t => new {
                ID = t.ID,
                FullName = t.TEACHER_CODE + " - " + t.USERS.FULL_NAME
            }).ToList();
            ViewBag.TEACHER_ID = new SelectList(teachers, "ID", "FullName");

            return View();
        }

        // POST: Xử lý thêm mới
        [HttpPost]
        public ActionResult CreateClass(CLASSES model, string[] selectedDays)
        {
            try
            {
                // 1. Xử lý Lịch học (Mảng checkbox -> Chuỗi "MONDAY,WEDNESDAY")
                string scheduleString = "";
                if (selectedDays != null && selectedDays.Length > 0)
                {
                    scheduleString = string.Join(",", selectedDays);
                }

                // 2. Khai báo biến Output để hứng lỗi từ SQL
                var outMessage = new System.Data.Entity.Core.Objects.ObjectParameter("Message", typeof(string));

                // 3. Gọi Stored Procedure (Đúng thứ tự tham số trong SQL)
                // sp_CreateClass(@CourseId, @Name, @TeacherId, @Capacity, @StartDate, @EndDate, @ScheduleDays, @ScheduleTime, @Classroom, @Message)
                db.sp_CreateClass(
                    model.COURSE_ID,        // Int
                    model.NAME,             // String
                    model.TEACHER_ID,       // Int
                    model.CAPACITY,         // Int
                    model.START_DATE,       // Date
                    model.END_DATE,         // Date
                    scheduleString,         // String (Lịch học)
                    model.SCHEDULE_TIME,    // String (Giờ học)
                    model.CLASSROOM,        // String
                    outMessage              // Output
                );

                string msg = outMessage.Value.ToString();

                if (msg.Contains("thành công"))
                {
                    TempData["Success"] = msg;
                    return RedirectToAction("Classes");
                }
                else
                {
                    ViewBag.Error = msg; // Lỗi Logic từ SQL (VD: Ngày KT < Ngày BĐ)
                }
            }
            catch (Exception ex)
            {
                ViewBag.Error = "Lỗi hệ thống: " + ex.Message;
            }

            // Nếu lỗi, load lại Dropdown để View không bị null
            ViewBag.COURSE_ID = new SelectList(db.COURSES, "ID", "NAME", model.COURSE_ID);
            var teachers = db.TEACHERS.Include("USERS").Select(t => new { ID = t.ID, FullName = t.TEACHER_CODE + " - " + t.USERS.FULL_NAME }).ToList();
            ViewBag.TEACHER_ID = new SelectList(teachers, "ID", "FullName", model.TEACHER_ID);

            return View(model);
        }

        [HttpPost]
        public ActionResult DeleteClass(int id)
        {
            try
            {
                var outMessage = new System.Data.Entity.Core.Objects.ObjectParameter("Message", typeof(string));

                // Gọi SP xóa (SP này sẽ check xem lớp có học sinh chưa)
                db.sp_DeleteClass(id, outMessage);

                string msg = outMessage.Value.ToString();

                if (msg.Contains("thành công"))
                {
                    TempData["Success"] = msg;
                }
                else
                {
                    TempData["Error"] = msg; // Lỗi ràng buộc dữ liệu
                }
            }
            catch (Exception ex)
            {
                TempData["Error"] = "Lỗi: " + ex.Message;
            }
            return RedirectToAction("Classes");
        }

        // GET: Quản lý Backup (Hiển thị danh sách)
        public ActionResult SystemMaintenance()
        {
            if (Session["UserRole"] == null || (int)Session["UserRole"] != 1) return RedirectToAction("Login", "Account");

            // Lấy lịch sử backup, sắp xếp mới nhất lên đầu
            var history = db.BACKUP_HISTORY.OrderByDescending(b => b.STARTED_AT).ToList();

            return View(history);
        }

        [HttpPost]
        public ActionResult CreateBackup(string type)
        {
            try
            {
                // 1. CẤU HÌNH ĐƯỜNG DẪN (Dùng ổ D huyền thoại của bạn)
                string sqlFolderPath = @"D:\Nguyen_Ngoc_Thinh\HQTCSDL\DB_DMT-Education-System\";

                // Thư mục trong Project (Để nộp bài)
                string projectPath = Server.MapPath("~/App_Data/Backup/");
                if (!System.IO.Directory.Exists(projectPath)) System.IO.Directory.CreateDirectory(projectPath);

                // 2. TẠO TÊN FILE THEO LOẠI
                string extension = (type == "LOG") ? ".trn" : ".bak";
                string fileName = type + "_BACKUP_" + DateTime.Now.ToString("yyyyMMdd_HHmmss") + extension;
                string fullSqlPath = sqlFolderPath + fileName; // Đường dẫn cho SQL Server ghi

                // 3. XÂY DỰNG CÂU LỆNH SQL TRỰC TIẾP (Bỏ qua SP)
                string dbName = "DMT_EDUCATION_SYSTEM";
                string sqlCommand = "";

                if (type == "FULL")
                {
                    // Full Backup: Sao lưu toàn bộ
                    sqlCommand = $"BACKUP DATABASE [{dbName}] TO DISK = '{fullSqlPath}' WITH FORMAT, INIT, NAME = 'Full Web Backup';";
                }
                else if (type == "DIFF")
                {
                    // Differential: Sao lưu thay đổi
                    sqlCommand = $"BACKUP DATABASE [{dbName}] TO DISK = '{fullSqlPath}' WITH DIFFERENTIAL, INIT, NAME = 'Diff Web Backup';";
                }
                else if (type == "LOG")
                {
                    // Transaction Log: Sao lưu nhật ký (Yêu cầu DB phải ở chế độ Full Recovery)
                    sqlCommand = $"BACKUP LOG [{dbName}] TO DISK = '{fullSqlPath}' WITH INIT, NAME = 'Log Web Backup';";
                }
                else
                {
                    // Mặc định Full
                    sqlCommand = $"BACKUP DATABASE [{dbName}] TO DISK = '{fullSqlPath}' WITH FORMAT, INIT, NAME = 'Full Web Backup';";
                    type = "FULL";
                }

                // 4. THỰC THI LỆNH (QUAN TRỌNG: DoNotEnsureTransaction để tránh lỗi)
                db.Database.ExecuteSqlCommand(System.Data.Entity.TransactionalBehavior.DoNotEnsureTransaction, sqlCommand);

                // 5. XỬ LÝ SAU KHI BACKUP THÀNH CÔNG
                if (System.IO.File.Exists(fullSqlPath))
                {
                    // A. Copy file về Project để nộp
                    string destFile = System.IO.Path.Combine(projectPath, fileName);
                    System.IO.File.Copy(fullSqlPath, destFile, true);

                    // B. Lấy kích thước file thật
                    long fileSize = new System.IO.FileInfo(fullSqlPath).Length;

                    // C. Ghi Log vào bảng Lịch sử (Thủ công vì không dùng SP nữa)
                    string logSql = $@"
                INSERT INTO BACKUP_HISTORY (BACKUP_NAME, BACKUP_PATH, BACKUP_TYPE, STATUS, STARTED_AT, COMPLETED_AT, BACKUP_SIZE) 
                VALUES ('{fileName}', '{fullSqlPath}', '{type}', 'COMPLETED', GETDATE(), GETDATE(), {fileSize})";

                    db.Database.ExecuteSqlCommand(logSql);

                    TempData["Success"] = $"Đã tạo {type} Backup thành công!";
                }
                else
                {
                    TempData["Error"] = "Lệnh SQL chạy xong nhưng không thấy file sinh ra. Vui lòng kiểm tra lại ổ D.";
                }
            }
            catch (Exception ex)
            {
                // Hiển thị lỗi chi tiết (Nếu lỗi LOG backup do chưa bật Full Recovery, nó sẽ hiện ở đây)
                var innerMessage = ex.InnerException != null ? ex.InnerException.Message : "";
                TempData["Error"] = "Lỗi: " + ex.Message + " " + innerMessage;
            }

            return RedirectToAction("SystemMaintenance");
        }

        [HttpPost]
        public ActionResult RestoreDatabase(int id)
        {
            try
            {
                // 1. Lấy thông tin bản backup người dùng ĐANG CHỌN
                var targetBackup = db.BACKUP_HISTORY.Find(id);
                if (targetBackup == null || !System.IO.File.Exists(targetBackup.BACKUP_PATH))
                {
                    TempData["Error"] = "File backup này không còn tồn tại trên ổ cứng!";
                    return RedirectToAction("SystemMaintenance");
                }

                string dbName = "DMT_EDUCATION_SYSTEM";
                string sqlCommand = "";

                // =================================================================================
                // LOGIC PHỨC TẠP: XỬ LÝ CHUỖI KHÔI PHỤC (RESTORE CHAIN)
                // =================================================================================

                // TRƯỜNG HỢP 1: NẾU CHỌN FILE FULL -> Restore thẳng luôn (Dễ nhất)
                if (targetBackup.BACKUP_TYPE == "FULL")
                {
                    sqlCommand = $@"
                USE master;
                ALTER DATABASE [{dbName}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
                RESTORE DATABASE [{dbName}] FROM DISK = '{targetBackup.BACKUP_PATH}' WITH REPLACE, RECOVERY;
                ALTER DATABASE [{dbName}] SET MULTI_USER;";
                }
                // TRƯỜNG HỢP 2: NẾU CHỌN DIFF HOẶC LOG -> Phải tìm bản FULL cha trước
                else
                {
                    // Tìm bản FULL gần nhất (có ID nhỏ hơn bản đang chọn)
                    var baseFullBackup = db.BACKUP_HISTORY
                                           .Where(b => b.BACKUP_TYPE == "FULL" && b.ID < targetBackup.ID)
                                           .OrderByDescending(b => b.ID) // Lấy cái mới nhất trong quá khứ
                                           .FirstOrDefault();

                    if (baseFullBackup == null || !System.IO.File.Exists(baseFullBackup.BACKUP_PATH))
                    {
                        TempData["Error"] = $"Không thể phục hồi bản {targetBackup.BACKUP_TYPE} này vì không tìm thấy bản FULL gốc trước đó!";
                        return RedirectToAction("SystemMaintenance");
                    }

                    // XÂY DỰNG CHUỖI LỆNH KÉP:
                    // Bước 1: Restore bản FULL trước (Chế độ NORECOVERY - Chờ nạp tiếp)
                    // Bước 2: Restore bản DIFF/LOG đã chọn (Chế độ RECOVERY - Hoàn tất)
                    sqlCommand = $@"
                USE master;
                ALTER DATABASE [{dbName}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
                
                -- BƯỚC 1: Nạp bản FULL nền tảng (NORECOVERY)
                RESTORE DATABASE [{dbName}] FROM DISK = '{baseFullBackup.BACKUP_PATH}' WITH REPLACE, NORECOVERY;
                
                -- BƯỚC 2: Nạp bản {targetBackup.BACKUP_TYPE} đè lên (RECOVERY)
                RESTORE LOG [{dbName}] FROM DISK = '{targetBackup.BACKUP_PATH}' WITH RECOVERY;
                
                ALTER DATABASE [{dbName}] SET MULTI_USER;";

                    // Lưu ý: Nếu là DIFF thì dùng lệnh RESTORE DATABASE, nếu là LOG thì RESTORE LOG
                    if (targetBackup.BACKUP_TYPE == "DIFF")
                    {
                        sqlCommand = sqlCommand.Replace("RESTORE LOG", "RESTORE DATABASE");
                    }
                }

                // =================================================================================
                // THỰC THI (Giữ nguyên như cũ)
                // =================================================================================
                string connStr = db.Database.Connection.ConnectionString;
                var builder = new System.Data.SqlClient.SqlConnectionStringBuilder(connStr);
                builder.InitialCatalog = "master";

                using (var connection = new System.Data.SqlClient.SqlConnection(builder.ConnectionString))
                {
                    connection.Open();
                    using (var command = new System.Data.SqlClient.SqlCommand(sqlCommand, connection))
                    {
                        command.ExecuteNonQuery();
                    }
                }

                Session.Clear();
                TempData["SuccessMessage"] = $"Phục hồi quy trình (Full -> {targetBackup.BACKUP_TYPE}) thành công! Vui lòng đăng nhập lại.";
                return RedirectToAction("Login", "Account");
            }
            catch (Exception ex)
            {
                TempData["Error"] = "Lỗi Restore: " + ex.Message;
                return RedirectToAction("SystemMaintenance");
            }
        }

    }
    public class StudentStat
    {
        public decimal GPA { get; set; }
        public decimal Debt { get; set; }
    }

    public class ClassStats
    {
        public int Progress { get; set; }
        public decimal AttendanceRate { get; set; }
    }

    public class TopClassInfo
    {
        public string CODE { get; set; }
        public string NAME { get; set; }
        public string TeacherName { get; set; }
        public int? CURRENT_STUDENTS { get; set; } // Nullable int vì SQL có thể null
        public int? CAPACITY { get; set; }
        public decimal? FillRate { get; set; }
    }
}
