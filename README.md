# صدى (Sada) — مسجل الصوت الذكي للأندرويد (مجاني وبدون إنترنت)

تطبيق أندرويد مجاني مصمم بواجهة عربية (RTL) مستوحاة من **Samsung Voice Recorder**، يدعم التسجيل المتواصل حتى **3 ساعات**، وتقسيم الملفات للنسخ السريع دون إنترنت، والتلخيص العربي الفوري المدمج.

## المميزات المُنفّذة فعلياً في المشروع
- **تسجيل خلفي حتى 3 ساعات متواصلة**: عبر [`RecordingService.kt`](android/app/src/main/kotlin/com/sada/sada_recorder/RecordingService.kt) بصيغة `AAC-LC 16 kHz / 48 kbps mono` (≈ **64.8 MB** فقط لكل 3 ساعات) مع `PARTIAL_WAKE_LOCK` وإشعار مستمر دون توقف عند قفل الشاشة.
- **وضع الخصوصية 100% بدون إنترنت**: تمت إزالة صلاحية `INTERNET` من [`AndroidManifest.xml`](android/app/src/main/AndroidManifest.xml).
- **واجهة مطابقة لـ Samsung Voice Recorder**: شاشة تسجيل فاتحة وداكنة مع موجة صوتية حمراء متناظرة ومؤقت رقمي كبير، قائمة تسجيلات مجمّعة، وشاشة عرض النص مع فصل المتحدثين والبحث وتصدير `SRT/VTT/TXT/Markdown`.
- **محرك تلخيص عربي مدمج فوري (0 MB)**: [`offline_summarizer.dart`](lib/services/offline_summarizer.dart) يعتمد خوارزمية **TextRank + TF-IDF** مع تطبيع العربية وتقنية **Hierarchical Map-Reduce** لتلخيص محاضرة 3 ساعات (أكثر من 30,000 كلمة) في أجزاء من الثانية داخل `Isolate`.
- **جدولة النسخ المتوازي السريع**: [`offline_transcriber.dart`](lib/services/offline_transcriber.dart) يتضمن `VadChunkPlanner` (شرائح 25 ثانية بتداخل ثانية واحدة) و`TurboBatchScheduler` للمعالجة المتوازية عبر الأنوية المتعددة.

## كيف تصل لسرعة البرق الفعلية عند ربط محرك AI محلي (اختياري)
> لتقليل حجم الـ APK وعدم تضمين ملفات نماذج ضخمة داخله، يوفر التطبيق طبقة ربط جاهزة `OfflineSttEngine` لتركيب أي محرك مجاني مفتوح المصدر:

1. **كشف الصمت `Silero VAD`**: يقص 25–40% من فترات الصمت في مقطع الـ 3 ساعات قبل إرسال الصوت للمحرك.
2. **محرك `whisper.cpp` (ARM64 NEON / Vulkan GPU)** أو **`sherpa-onnx` (Zipformer/SenseVoice INT8)**:
   - مع نموذج `ggml-tiny-q5_1.bin` (~32 MB) أو `sherpa-zipformer-int8.onnx` (~75 MB): ~15× إلى 30× أسرع من الوقت الفعلي (أي **6 إلى 12 دقيقة** لنسخ 3 ساعات على هواتف Snapdragon 8 الحديثة).
   - مع نموذج `ggml-small-q5_1.bin` (~185 MB): دقة ممتازة جداً للعربية واللهجات.
3. **التسريع بالعتاد**: تفعيل `NNAPI / QNN (Qualcomm NPU)` أو `Vulkan GPU` عبر Android NDK.
4. **التلخيص التوليدي الاختياري**: ربط `llama.cpp` مع `Qwen2.5-1.5B-Instruct Q4_K_M` (~980 MB) لمن يريد صياغة توليدية أعمق بجانب التلخيص الاستخلاصي الفوري المدمج.

## التحقق والاختبارات
```bash
flutter analyze
flutter test
flutter build apk --debug
```
