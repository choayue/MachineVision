#ifndef CAMERAPARAMETERSCHEMA_H
#define CAMERAPARAMETERSCHEMA_H

#include <QVariantMap>

// Declarative camera parameter metadata. The schema is descriptive only:
// parameter maps remain the source of truth and unknown keys are never dropped.
namespace CameraParameterSchema {

constexpr int CurrentVersion = 1;

QVariantMap normalize(const QVariantMap &raw);
QVariantMap inferFromValues(const QVariantMap &values);
bool isEmpty(const QVariantMap &schema);
bool isSupported(const QVariantMap &schema);

QStringList parameterKeys(const QVariantMap &schema);
QVariantMap parameterByKey(const QVariantMap &schema, const QString &key);

QVariantMap mergePatch(const QVariantMap &base, const QVariantMap &patch);
QVariantMap mergeResult(const QVariantMap &base,
                        const QVariantMap &patch,
                        const QVariantMap &reported);
QVariantMap filterKnown(const QVariantMap &schema,
                        const QVariantMap &values);
QVariantMap filterCompatible(const QVariantMap &schema,
                             const QVariantMap &values);

// Applies declarative target-schema migrations (renames, value maps, numeric
// scale/offset, optional clamping) for a source preset identity. Unknown and
// unmapped values are never dropped implicitly. Returns { ok, matched,
// migrationIds, parameters, applied, skipped }.
QVariantMap migrationPlan(const QVariantMap &schema,
                          const QVariantMap &sourceIdentity,
                          const QVariantMap &sourceParameters);

// Returns { key: { code, message, ... } } for schema-known fields only.
QVariantMap validate(const QVariantMap &schema,
                     const QVariantMap &values,
                     const QVariantMap &previous = {});

QString fingerprint(const QVariantMap &schema);
bool optionValueEquals(const QVariant &left, const QVariant &right);

} // namespace CameraParameterSchema

#endif // CAMERAPARAMETERSCHEMA_H
