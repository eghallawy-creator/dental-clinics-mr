import React from "react";
import { createRoot } from "react-dom/client";
import { OdontogramShell, exportStatus } from "react-advanced-odontogram";
import "react-advanced-odontogram/style.css";
import "./styles.css";

function registerOfflineShell(): void {
  if (!("serviceWorker" in navigator) || !import.meta.env.PROD) return;
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("/sw.js", { scope: "/" }).catch((error: unknown) => {
      console.error("PWA service worker registration failed", error);
    });
  });
}

function saveDemo(): void {
  const snapshot = exportStatus();
  const json = JSON.stringify({
    kind: "dental-mr-chart-demo",
    version: 1,
    createdAt: new Date().toISOString(),
    chart: snapshot,
  }, null, 2);
  const url = URL.createObjectURL(new Blob([json], { type: "application/json" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = "synthetic-dental-chart.json";
  link.click();
  URL.revokeObjectURL(url);
}

function App() {
  return (
    <main className="page">
      <header className="header">
        <div>
          <p className="eyebrow">Dental Clinics MR · نموذج مستقل</p>
          <h1>مخطط الأسنان التفاعلي</h1>
          <p>FDI · حالات الأسنان · اللثة · تصدير JSON</p>
        </div>
        <button className="download" onClick={saveDemo} type="button">
          تصدير الرسم التجريبي JSON
        </button>
      </header>
      <div className="warning" role="alert">
        نموذج برمجي باستخدام React Advanced Odontogram بترخيص MIT.
        لا تدخل بيانات مرضى حقيقية؛ لا توجد مصادقة أو مزامنة أو تشفير في هذه الصفحة المستقلة.
        يعمل التخزين دون اتصال لملفات واجهة التطبيق الثابتة فقط، وليس لسجلات المرضى.
      </div>
      <section className="chart" dir="ltr" aria-label="Odontogram FDI interactive editor">
        <OdontogramShell language="ar" numberingSystem="FDI" darkMode={false} />
      </section>
      <footer>
        تم دمج مكتبة
        {" "}
        <a href="https://github.com/ZoliQua/React-Advanced-Odontogram" target="_blank" rel="noreferrer">
          React Advanced Odontogram
        </a>
        {" "} فعليًا. راجع إشعارات التراخيص.
      </footer>
    </main>
  );
}
const root = document.getElementById("root");
if (!root) throw new Error("Missing root element");
registerOfflineShell();
createRoot(root).render(<React.StrictMode><App /></React.StrictMode>);
