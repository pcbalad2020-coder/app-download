# Download

تطبيق Flutter لإدارة التنزيلات.

## إنشاء ملف IPA عبر GitHub

عند رفع المشروع إلى الفرع `main`، أو تشغيل سير العمل يدوياً من تبويب **Actions**، سيُبنى تطبيق iOS بدون توقيع ويُرفق باسم `download-unsigned-ipa`.

لتنزيله:

1. افتح تبويب **Actions** في المستودع واختر آخر تشغيل ناجح لسير العمل **Build iOS IPA**.
2. نزّل الأثر **download-unsigned-ipa** وفك ضغطه للحصول على `download-unsigned.ipa`.
3. افتح الملف في Sideloadly، وصِل iPhone، ثم وقّعه باستخدام Apple ID واتبع خطوات التثبيت في Sideloadly.

ملف IPA الذي ينشئه GitHub غير موقّع؛ لا يمكن تثبيته مباشرةً قبل توقيعه بواسطة Sideloadly. يحتفظ GitHub بالأثر لمدة 14 يوماً.
