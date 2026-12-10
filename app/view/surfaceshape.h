/*
    SPDX-FileCopyrightText: 2026 Latte Dock NG contributors
    SPDX-License-Identifier: GPL-2.0-or-later

    Client side of the KOS surface-shape protocol, adapted from NextKDE's
    Kos.SurfaceShape QML plugin.  It publishes one rounded shape on the dock
    window so the KWin Glass effect can draw the blurred backdrop, refraction
    and rim light underneath the dock's own (otherwise transparent) panel.
*/

#ifndef LATTESURFACESHAPE_H
#define LATTESURFACESHAPE_H

#include <QColor>
#include <QList>
#include <QMetaObject>
#include <QObject>
#include <QPointer>
#include <QRectF>

class QQuickItem;
class QQuickWindow;
struct kos_surface_shape_v1;
struct wl_surface;

namespace Latte {

class SurfaceShapeSyncItem;

class SurfaceShape : public QObject
{
    Q_OBJECT

    //! True while the compositor advertises the shape protocol and is new
    //! enough for the material/tint requests this client sends (v8).
    Q_PROPERTY(bool available READ available NOTIFY availableChanged)
    //! True once a wl_surface has been bound and the declarative shape exists.
    Q_PROPERTY(bool active READ isActive NOTIFY activeChanged)
    //! Item whose scene rectangle becomes the shape. Usually the dock capsule.
    Q_PROPERTY(QQuickItem *target READ target WRITE setTarget NOTIFY targetChanged)
    Q_PROPERTY(bool enabled READ isEnabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(qreal radius READ radius WRITE setRadius NOTIFY radiusChanged)
    //! Superellipse exponent; 2 is a circular corner.
    Q_PROPERTY(qreal exponent READ exponent WRITE setExponent NOTIFY exponentChanged)
    Q_PROPERTY(int effectType READ effectType WRITE setEffectType NOTIFY effectTypeChanged)
    Q_PROPERTY(int material READ material WRITE setMaterial NOTIFY materialChanged)
    Q_PROPERTY(int tintMode READ tintMode WRITE setTintMode NOTIFY tintModeChanged)
    Q_PROPERTY(QColor tintColor READ tintColor WRITE setTintColor NOTIFY tintColorChanged)
    Q_PROPERTY(qreal tintOpacity READ tintOpacity WRITE setTintOpacity NOTIFY tintOpacityChanged)
    //! Fade for the whole compositor material, independent of the tint.
    Q_PROPERTY(qreal materialOpacity READ materialOpacity WRITE setMaterialOpacity NOTIFY materialOpacityChanged)
    Q_PROPERTY(bool scrimEnabled READ scrimEnabled WRITE setScrimEnabled NOTIFY scrimEnabledChanged)
    //! 0 darkens bright backdrops, 1 lightens dark ones.
    Q_PROPERTY(int scrimTint READ scrimTint WRITE setScrimTint NOTIFY scrimTintChanged)
    Q_PROPERTY(qreal scrimCap READ scrimCap WRITE setScrimCap NOTIFY scrimCapChanged)
    Q_PROPERTY(qreal scrimDecay READ scrimDecay WRITE setScrimDecay NOTIFY scrimDecayChanged)
    //! Backdrop blur radius in logical pixels; 0 shows the backdrop undisturbed.
    Q_PROPERTY(qreal blurSigma READ blurSigma WRITE setBlurSigma NOTIFY blurSigmaChanged)
    //! Protocol v9 pointer mask: bit 0 hover light, bit 1 lens parallax,
    //! bit 2 click ripple.
    Q_PROPERTY(int pointerEffects READ pointerEffects WRITE setPointerEffects NOTIFY pointerEffectsChanged)

public:
    enum Effect {
        Liquid = 0,
        Frosted = 1
    };
    Q_ENUM(Effect)

    enum Material {
        Clear = 0,
        Regular = 1,
        Thick = 2
    };
    Q_ENUM(Material)

    enum TintMode {
        NoTint = 0,
        Fixed = 1,
        Graphite = 2,
        Pearl = 3
    };
    Q_ENUM(TintMode)

    explicit SurfaceShape(QObject *parent = nullptr);
    ~SurfaceShape() override;

    bool available() const;
    bool isActive() const;

    QQuickItem *target() const;
    void setTarget(QQuickItem *target);

    bool isEnabled() const;
    void setEnabled(bool enabled);

    qreal radius() const;
    void setRadius(qreal radius);

    qreal exponent() const;
    void setExponent(qreal exponent);

    int effectType() const;
    void setEffectType(int effectType);

    int material() const;
    void setMaterial(int material);

    int tintMode() const;
    void setTintMode(int tintMode);

    QColor tintColor() const;
    void setTintColor(const QColor &color);

    qreal tintOpacity() const;
    void setTintOpacity(qreal opacity);

    qreal materialOpacity() const;
    void setMaterialOpacity(qreal opacity);

    bool scrimEnabled() const;
    void setScrimEnabled(bool enabled);

    int scrimTint() const;
    void setScrimTint(int tint);

    qreal scrimCap() const;
    void setScrimCap(qreal cap);

    qreal scrimDecay() const;
    void setScrimDecay(qreal decay);

    qreal blurSigma() const;
    void setBlurSigma(qreal sigma);

    int pointerEffects() const;
    void setPointerEffects(int flags);

Q_SIGNALS:
    void availableChanged();
    void activeChanged();
    void targetChanged();
    void enabledChanged();
    void radiusChanged();
    void exponentChanged();
    void effectTypeChanged();
    void materialChanged();
    void tintModeChanged();
    void tintColorChanged();
    void tintOpacityChanged();
    void materialOpacityChanged();
    void scrimEnabledChanged();
    void scrimTintChanged();
    void scrimCapChanged();
    void scrimDecayChanged();
    void blurSigmaChanged();
    void pointerEffectsChanged();

private Q_SLOTS:
    void scheduleSync();
    void sync();
    void handleWindowChanged(QQuickWindow *window);
    void rewireAncestors();

private:
    friend class SurfaceShapeSyncItem;

    bool eventFilter(QObject *watched, QEvent *event) override;
    void releaseShape();
    void disconnectAncestors();
    wl_surface *nativeSurface() const;

    QPointer<QQuickItem> m_target;
    QPointer<QQuickWindow> m_window;
    QPointer<QQuickItem> m_syncItem;
    kos_surface_shape_v1 *m_shape = nullptr;
    wl_surface *m_surface = nullptr;

    qreal m_radius = 0.0;
    qreal m_exponent = 2.0;
    int m_effectType = Liquid;
    int m_material = Regular;
    int m_tintMode = NoTint;
    QColor m_tintColor = Qt::black;
    qreal m_tintOpacity = 0.0;
    qreal m_materialOpacity = 1.0;
    bool m_scrimEnabled = false;
    int m_scrimTint = 0;
    qreal m_scrimCap = 0.0;
    qreal m_scrimDecay = 1.0;
    qreal m_blurSigma = 0.0;
    int m_pointerEffects = 0x7;
    bool m_enabled = true;
    bool m_syncPending = false;

    QList<QMetaObject::Connection> m_ancestorConnections;
    QMetaObject::Connection m_windowVisibleConnection;
};

} // namespace Latte

#endif
