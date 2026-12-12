#ifndef THEAVER_ASR_H
#define THEAVER_ASR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TheaverAsrModels TheaverAsrModels;
typedef struct TheaverLidModel TheaverLidModel;
typedef struct TheaverAsrSession TheaverAsrSession;

uint32_t theaver_asr_version(void);
void theaver_asr_string_free(char *ptr);

TheaverLidModel *theaver_lid_load(const uint8_t *model_ptr, size_t model_len, char *err, size_t err_len);
void theaver_lid_free(TheaverLidModel *m);
char *theaver_lid_detect_pcm(const TheaverLidModel *m, const float *pcm, size_t n, uint32_t sample_rate,
                             const char *allowed_langs_csv, int exact);

int theaver_asr_decode_file_pcm16k(const char *file_path, float **out_pcm, size_t *out_len, char *err, size_t err_len);
void theaver_asr_free_pcm(float *ptr, size_t len);

TheaverAsrModels *theaver_asr_models_load(const uint8_t *asr_ptr, size_t asr_len, const uint8_t *vad_ptr,
                                          size_t vad_len, const uint8_t *para_ptr, size_t para_len, uint32_t threads,
                                          char *err, size_t err_len);
void theaver_asr_models_free(TheaverAsrModels *m);
char *theaver_asr_transcribe_pcm(const TheaverAsrModels *m, const float *pcm, size_t n, const char *langs_csv,
                                 uint32_t beam);
char *theaver_asr_transcribe_file(const TheaverAsrModels *m, const char *file_path, const char *langs_csv,
                                  uint32_t beam);

TheaverAsrSession *theaver_asr_session_new(const TheaverAsrModels *m, const char *langs_csv, const char *start_lang,
                                           uint32_t beam, int low_cpu);
char *theaver_asr_session_push_i16(TheaverAsrSession *s, const int16_t *pcm_i16, size_t n);
char *theaver_asr_session_finish(TheaverAsrSession *s);
void theaver_asr_session_free(TheaverAsrSession *s);

#ifdef __cplusplus
}
#endif

#endif
