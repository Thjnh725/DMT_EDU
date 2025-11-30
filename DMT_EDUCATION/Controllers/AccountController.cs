using DMT_EDUCATION.Models;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Web;
using System.Web.Mvc;

namespace DMT_EDUCATION.Controllers
{
    public class AccountController : Controller
    {
        private DMT_EDUCATION_SYSTEMEntities db = new DMT_EDUCATION_SYSTEMEntities();

        // GET: Login
        public ActionResult Login()
        {
            if (Session["UserID"] != null)
            {
                return RedirectToAction("Index", "Home");
            }
            return View();
        }


        // POST: Login
        [HttpPost]
        public ActionResult Login(string email, string password)
        {
            // 1. Kiểm tra dữ liệu nhập vào
            if (string.IsNullOrEmpty(email) || string.IsNullOrEmpty(password))
            {
                ViewBag.Error = "Vui lòng nhập đầy đủ thông tin!";
                return View();
            }

            try
            {
                var user = db.USERS.SingleOrDefault(u => u.EMAIL == email);

                if (user != null)
                {
                    if (user.STATUS == false)
                    {
                        ViewBag.Error = "Tài khoản đã bị khóa!";
                        return View(); 
                    }

                    // Kiểm tra mật khẩu
                    if (user.PASSWORD_HASH == password)
                    {
                        // Lưu Session
                        Session["UserID"] = user.ID;
                        Session["UserName"] = user.FULL_NAME;
                        Session["UserEmail"] = user.EMAIL;
                        Session["UserRole"] = user.ROLE_ID;
                        Session["UserAvatar"] = user.AVATAR_URL;

                        // Phân quyền chuyển hướng
                        switch (user.ROLE_ID)
                        {
                            case 1: // Admin -> Vào Dashboard
                                return RedirectToAction("Dashboard", "Admin");

                            default: // Các role khác -> Về trang chủ
                                return RedirectToAction("Index", "Home");
                        }
                    }
                }

                

                ViewBag.Error = "Email hoặc Mật khẩu không đúng!";
                return View(); 
            }
            catch (Exception ex)
            {
                ViewBag.Error = "Lỗi hệ thống: " + ex.Message;
                return View();
            }
        }


        // Logout
        public ActionResult Logout()
        {
            Session.Clear();
            return RedirectToAction("Index", "Home");
        }
    }
}
