/*
    SPDX-FileCopyrightText: 2026 Latte Dock NG contributors
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include "surfaceshape.h"

#include "wayland-kos-surface-shape-v1-client-protocol.h"

#include <QEvent>
#include <QGuiApplication>
#include <QHash>
#include <QLoggingCategory>
#include <QPlatformSurfaceEvent>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSet>
#include <QtGui/qguiapplication_platform.h>
#include <QtGui/qpa/qplatformwindow_p.h>

#include <algorithm>
#include <cmath>
#include <utility>
#include <wayland-client-core.h>
#include <wayland-client.h>

Q_LOGGING_CATEGORY(surfaceShapeLog, "latte.surfaceShape", QtWarningMsg)

using Latte::SurfaceShape;

//! Same rationale as NextKDE's sync item: polish runs on the GUI thread after
//! layout and animation, before the frame's wl_surface commit. Publishing the
//! shape from a zero-delay timer instead can land after that commit, leaving
//! the glass one frame behind the animated capsule.
class Latte::SurfaceShapeSyncItem : public QQuickItem
{
public:
    explicit SurfaceShapeSyncItem(QQuickWindow *window)
        : QQuickItem(window->contentItem())
    {
        setAcceptedMouseButtons(Qt::NoButton);
        connect(window, &QObject::destroyed, this, [window] { items.remove(window); });
    }

    static SurfaceShapeSyncItem *attach(SurfaceShape *shape, QQuickWindow *window)
    {
        auto *item = items.value(window);
        if (!item) {
            item = new SurfaceShapeSyncItem(window);
            items.insert(window, item);
        }
        item->shapes.insert(shape);
        return item;
    }

    void detach(SurfaceShape *shape)
    {
        shapes.remove(shape);
        if (shapes.isEmpty()) {
            items.remove(window());
            delete this;
        }
    }

protected:
    void updatePolish() override;

private:
    static QHash<QQuickWindow *, SurfaceShapeSyncItem *> items;
    QSet<SurfaceShape *> shapes;
};

QHash<QQuickWindow *, Latte::SurfaceShapeSyncItem *> Latte::SurfaceShapeSyncItem::items;

namespace {

//! Effective visibility has to include ancestor opacity: the dock fades its
//! capsule during reveal, and the compositor cannot tell a transparent panel
//! from a missing one, so publishing an enabled shape would paint glass for
//! something the user cannot see.
bool effectivelyShown(const QQuickItem *item)
{
    for (const QQuickItem *ancestor = item; ancestor; ancestor = ancestor->parentItem()) {
        if (!ancestor->isVisible() || ancestor->opacity() <= 0.0) {
            return false;
        }
    }
    QQuickWindow *window = item ? item->window() : nullptr;
    return !window || window->isVisible();
}

class ShapeProtocol : public QObject
{
    Q_OBJECT

public:
    static ShapeProtocol &instance()
    {
        static ShapeProtocol protocol;
        return protocol;
    }

    kos_surface_shape_manager_v1 *manager() const { return m_manager; }

Q_SIGNALS:
    void available();
    void unavailable();

private:
    ShapeProtocol()
    {
        auto *native = qGuiApp ? qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>() : nullptr;
        if (!native) {
            return;
        }
        m_registry = wl_display_get_registry(native->display());
        static const wl_registry_listener listener{global, globalRemove};
        wl_registry_add_listener(m_registry, &listener, this);
        wl_display_flush(native->display());
    }

    ~ShapeProtocol() override
    {
        //! The Wayland connection is usually torn down before application
        //! exit, so never dereference a stale display or proxy here.
        auto *native = qGuiApp ? qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>() : nullptr;
        if (!native || !native->display()) {
            return;
        }
        if (m_manager) {
            kos_surface_shape_manager_v1_destroy(m_manager);
            m_manager = nullptr;
        }
        if (m_registry) {
            wl_registry_destroy(m_registry);
            m_registry = nullptr;
        }
    }

    static void global(void *data, wl_registry *registry, uint32_t name,
                       const char *interface, uint32_t version)
    {
        auto *self = static_cast<ShapeProtocol *>(data);
        if (qstrcmp(interface, kos_surface_shape_manager_v1_interface.name) != 0) {
            return;
        }
        self->m_manager = static_cast<kos_surface_shape_manager_v1 *>(
            wl_registry_bind(registry, name, &kos_surface_shape_manager_v1_interface,
                             std::min(version, 9u)));
        self->m_globalName = name;
        Q_EMIT self->available();
    }

    static void globalRemove(void *data, wl_registry *, uint32_t name)
    {
        auto *self = static_cast<ShapeProtocol *>(data);
        if (name != self->m_globalName) {
            return;
        }
        Q_EMIT self->unavailable();
        if (self->m_manager) {
            //! The compositor blanked its implementation on the way out; drop
            //! the proxy locally instead of dispatching destroy against null.
            wl_proxy_destroy(reinterpret_cast<wl_proxy *>(self->m_manager));
        }
        self->m_manager = nullptr;
        self->m_globalName = 0;
    }

    wl_registry *m_registry = nullptr;
    kos_surface_shape_manager_v1 *m_manager = nullptr;
    uint32_t m_globalName = 0;
};

int shapeVersion(const kos_surface_shape_v1 *shape)
{
    return shape ? wl_proxy_get_version(reinterpret_cast<wl_proxy *>(const_cast<kos_surface_shape_v1 *>(shape))) : 0;
}

} // namespace

void Latte::SurfaceShapeSyncItem::updatePolish()
{
    wl_surface *surface = nullptr;
    QQuickItem *updateItem = nullptr;
    bool dirty = false;
    for (SurfaceShape *shape : std::as_const(shapes)) {
        if (!shape->m_syncPending) {
            continue;
        }
        shape->sync();
        if (shape->m_surface) {
            surface = shape->m_surface;
            updateItem = shape->m_target;
        }
        dirty = true;
    }
    auto *manager = ShapeProtocol::instance().manager();
    if (dirty && surface && manager
        && wl_proxy_get_version(reinterpret_cast<wl_proxy *>(manager)) >= 8) {
        kos_surface_shape_manager_v1_commit(manager, surface);
        //! The shape batch is only applied on the next wl_surface commit.
        //! Damage only the capsule: the dock window includes a large
        //! transparent auto-hide margin, and repainting all of it every frame
        //! made hover animation needlessly expensive.
        if (updateItem) {
            updateItem->update();
        } else {
            window()->update();
        }
    }
}

SurfaceShape::SurfaceShape(QObject *parent)
    : QObject(parent)
{
    connect(&ShapeProtocol::instance(), &ShapeProtocol::available, this, [this] {
        Q_EMIT availableChanged();
        scheduleSync();
    });
    connect(&ShapeProtocol::instance(), &ShapeProtocol::unavailable, this, [this] {
        releaseShape();
        Q_EMIT availableChanged();
    });
}

SurfaceShape::~SurfaceShape()
{
    if (m_syncItem) {
        static_cast<SurfaceShapeSyncItem *>(m_syncItem.data())->detach(this);
    }
    m_syncItem = nullptr;
    releaseShape();
    disconnectAncestors();
}

bool SurfaceShape::available() const
{
    auto *manager = ShapeProtocol::instance().manager();
    return manager
        && wl_proxy_get_version(reinterpret_cast<wl_proxy *>(manager)) >= 8;
}

bool SurfaceShape::isActive() const
{
    return m_shape != nullptr;
}

bool SurfaceShape::isEnabled() const
{
    return m_enabled;
}

qreal SurfaceShape::radius() const
{
    return m_radius;
}

qreal SurfaceShape::exponent() const
{
    return m_exponent;
}

int SurfaceShape::effectType() const
{
    return m_effectType;
}

int SurfaceShape::material() const
{
    return m_material;
}

int SurfaceShape::tintMode() const
{
    return m_tintMode;
}

QColor SurfaceShape::tintColor() const
{
    return m_tintColor;
}

qreal SurfaceShape::tintOpacity() const
{
    return m_tintOpacity;
}

qreal SurfaceShape::materialOpacity() const
{
    return m_materialOpacity;
}

bool SurfaceShape::scrimEnabled() const
{
    return m_scrimEnabled;
}

int SurfaceShape::scrimTint() const
{
    return m_scrimTint;
}

qreal SurfaceShape::scrimCap() const
{
    return m_scrimCap;
}

qreal SurfaceShape::scrimDecay() const
{
    return m_scrimDecay;
}

qreal SurfaceShape::blurSigma() const
{
    return m_blurSigma;
}

int SurfaceShape::pointerEffects() const
{
    return m_pointerEffects;
}

QQuickItem *SurfaceShape::target() const
{
    return m_target;
}

void SurfaceShape::setTarget(QQuickItem *target)
{
    if (m_target == target) {
        return;
    }
    if (m_target) {
        disconnect(m_target, nullptr, this, nullptr);
    }
    m_target = target;
    if (m_target) {
        connect(m_target, &QQuickItem::windowChanged, this, &SurfaceShape::handleWindowChanged);
        connect(m_target, &QQuickItem::xChanged, this, &SurfaceShape::scheduleSync);
        connect(m_target, &QQuickItem::yChanged, this, &SurfaceShape::scheduleSync);
        connect(m_target, &QQuickItem::widthChanged, this, &SurfaceShape::scheduleSync);
        connect(m_target, &QQuickItem::heightChanged, this, &SurfaceShape::scheduleSync);
        //! Scale/rotation move the mapped scene rect without touching x/y.
        connect(m_target, &QQuickItem::scaleChanged, this, &SurfaceShape::scheduleSync);
        connect(m_target, &QQuickItem::rotationChanged, this, &SurfaceShape::scheduleSync);
        connect(m_target, &QQuickItem::visibleChanged, this, &SurfaceShape::scheduleSync);
        connect(m_target, &QQuickItem::opacityChanged, this, &SurfaceShape::scheduleSync);
        connect(m_target, &QQuickItem::parentChanged, this, &SurfaceShape::rewireAncestors);
        rewireAncestors();
        handleWindowChanged(m_target->window());
    } else {
        disconnectAncestors();
        handleWindowChanged(nullptr);
    }
    Q_EMIT targetChanged();
}

void SurfaceShape::rewireAncestors()
{
    disconnectAncestors();
    for (QQuickItem *item = m_target ? m_target->parentItem() : nullptr;
         item; item = item->parentItem()) {
        m_ancestorConnections.append(connect(item, &QQuickItem::xChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::yChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::widthChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::heightChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::scaleChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::rotationChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::visibleChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::opacityChanged,
                                             this, &SurfaceShape::scheduleSync));
        m_ancestorConnections.append(connect(item, &QQuickItem::parentChanged,
                                             this, &SurfaceShape::rewireAncestors));
    }
    scheduleSync();
}

void SurfaceShape::disconnectAncestors()
{
    for (const QMetaObject::Connection &connection : std::as_const(m_ancestorConnections)) {
        disconnect(connection);
    }
    m_ancestorConnections.clear();
}

void SurfaceShape::handleWindowChanged(QQuickWindow *window)
{
    if (m_window == window) {
        scheduleSync();
        return;
    }
    if (m_window) {
        m_window->removeEventFilter(this);
        disconnect(m_windowVisibleConnection);
    }
    if (m_syncItem) {
        static_cast<SurfaceShapeSyncItem *>(m_syncItem.data())->detach(this);
    }
    m_syncItem = nullptr;
    m_syncPending = false;
    releaseShape();
    m_window = window;
    if (m_window) {
        m_window->installEventFilter(this);
        m_windowVisibleConnection = connect(m_window, &QQuickWindow::visibleChanged,
                                            this, &SurfaceShape::scheduleSync);
        m_syncItem = SurfaceShapeSyncItem::attach(this, m_window);
    }
    rewireAncestors();
}

bool SurfaceShape::eventFilter(QObject *watched, QEvent *event)
{
    if (watched == m_window && event->type() == QEvent::PlatformSurface) {
        const auto *surfaceEvent = static_cast<QPlatformSurfaceEvent *>(event);
        if (surfaceEvent->surfaceEventType() == QPlatformSurfaceEvent::SurfaceAboutToBeDestroyed) {
            //! Output migration can replace the wl_surface while the window
            //! survives; drop the old proxy before the address is reused.
            releaseShape();
        } else {
            scheduleSync();
        }
    }
    return QObject::eventFilter(watched, event);
}

wl_surface *SurfaceShape::nativeSurface() const
{
    if (!m_window || !m_window->handle()) {
        return nullptr;
    }
    auto *native = m_window->nativeInterface<QNativeInterface::Private::QWaylandWindow>();
    return native ? native->surface() : nullptr;
}

void SurfaceShape::setEnabled(bool enabled)
{
    if (m_enabled == enabled) {
        return;
    }
    m_enabled = enabled;
    Q_EMIT enabledChanged();
    scheduleSync();
}

void SurfaceShape::setRadius(qreal radius)
{
    radius = std::max<qreal>(0.0, radius);
    if (qFuzzyCompare(m_radius, radius)) {
        return;
    }
    m_radius = radius;
    Q_EMIT radiusChanged();
    scheduleSync();
}

void SurfaceShape::setExponent(qreal exponent)
{
    exponent = std::clamp<qreal>(exponent, 2.0, 8.0);
    if (qFuzzyCompare(m_exponent, exponent)) {
        return;
    }
    m_exponent = exponent;
    Q_EMIT exponentChanged();
    scheduleSync();
}

void SurfaceShape::setEffectType(int effectType)
{
    effectType = std::clamp(effectType, 0, 1);
    if (m_effectType == effectType) {
        return;
    }
    m_effectType = effectType;
    Q_EMIT effectTypeChanged();
    scheduleSync();
}

void SurfaceShape::setMaterial(int material)
{
    material = std::clamp(material, 0, 2);
    if (m_material == material) {
        return;
    }
    m_material = material;
    Q_EMIT materialChanged();
    scheduleSync();
}

void SurfaceShape::setTintMode(int tintMode)
{
    tintMode = std::clamp(tintMode, 0, 3);
    if (m_tintMode == tintMode) {
        return;
    }
    m_tintMode = tintMode;
    Q_EMIT tintModeChanged();
    scheduleSync();
}

void SurfaceShape::setTintColor(const QColor &color)
{
    if (m_tintColor == color) {
        return;
    }
    m_tintColor = color;
    Q_EMIT tintColorChanged();
    scheduleSync();
}

void SurfaceShape::setTintOpacity(qreal opacity)
{
    opacity = std::isfinite(opacity) ? std::clamp<qreal>(opacity, 0.0, 1.0) : 0.0;
    if (qFuzzyCompare(m_tintOpacity, opacity)) {
        return;
    }
    m_tintOpacity = opacity;
    Q_EMIT tintOpacityChanged();
    scheduleSync();
}

void SurfaceShape::setMaterialOpacity(qreal opacity)
{
    opacity = std::isfinite(opacity) ? std::clamp<qreal>(opacity, 0.0, 1.0) : 0.0;
    if (qFuzzyCompare(m_materialOpacity, opacity)) {
        return;
    }
    m_materialOpacity = opacity;
    Q_EMIT materialOpacityChanged();
    scheduleSync();
}

void SurfaceShape::setScrimEnabled(bool enabled)
{
    if (m_scrimEnabled == enabled) {
        return;
    }
    m_scrimEnabled = enabled;
    Q_EMIT scrimEnabledChanged();
    scheduleSync();
}

void SurfaceShape::setScrimTint(int tint)
{
    tint = (tint == 1) ? 1 : 0;
    if (m_scrimTint == tint) {
        return;
    }
    m_scrimTint = tint;
    Q_EMIT scrimTintChanged();
    scheduleSync();
}

void SurfaceShape::setScrimCap(qreal cap)
{
    cap = std::clamp<qreal>(cap, 0.0, 1.0);
    if (qFuzzyCompare(m_scrimCap, cap)) {
        return;
    }
    m_scrimCap = cap;
    Q_EMIT scrimCapChanged();
    scheduleSync();
}

void SurfaceShape::setScrimDecay(qreal decay)
{
    decay = std::clamp<qreal>(decay, 0.0, 4.0);
    if (qFuzzyCompare(m_scrimDecay, decay)) {
        return;
    }
    m_scrimDecay = decay;
    Q_EMIT scrimDecayChanged();
    scheduleSync();
}

void SurfaceShape::setBlurSigma(qreal sigma)
{
    sigma = std::isfinite(sigma) ? std::clamp<qreal>(sigma, 0.0, 32.0) : 0.0;
    if (qFuzzyCompare(m_blurSigma, sigma)) {
        return;
    }
    m_blurSigma = sigma;
    Q_EMIT blurSigmaChanged();
    scheduleSync();
}

void SurfaceShape::setPointerEffects(int flags)
{
    flags = std::clamp(flags, 0, 0x7);
    if (m_pointerEffects == flags) {
        return;
    }
    m_pointerEffects = flags;
    Q_EMIT pointerEffectsChanged();
    scheduleSync();
}

void SurfaceShape::scheduleSync()
{
    if (m_syncPending || !m_syncItem) {
        return;
    }
    m_syncPending = true;
    m_syncItem->polish();
}

void SurfaceShape::sync()
{
    m_syncPending = false;
    if (!m_target || !m_window) {
        releaseShape();
        return;
    }
    wl_surface *surface = nativeSurface();
    auto *manager = ShapeProtocol::instance().manager();
    if (!surface || !manager) {
        releaseShape();
        return;
    }
    if (surface != m_surface) {
        releaseShape();
        m_surface = surface;
        m_shape = kos_surface_shape_manager_v1_get_shape(manager, surface);
        qCDebug(surfaceShapeLog) << "shape created" << m_surface
                                 << m_target->objectName();
        Q_EMIT activeChanged();
    }

    const QRectF geometry = m_target->mapRectToScene(
        QRectF(0, 0, m_target->width(), m_target->height()));
    kos_surface_shape_v1_set_geometry(m_shape,
        qRound(geometry.x()), qRound(geometry.y()),
        qRound(geometry.width()), qRound(geometry.height()));

    //! Radius travels in surface units; a scaled capsule needs the same scale
    //! the mapped geometry picked up, otherwise the corners drift from the
    //! (also scaled) client painting.
    const qreal sceneScale = m_target->width() > 0 ? geometry.width() / m_target->width() : 1.0;
    kos_surface_shape_v1_set_corner(m_shape,
        wl_fixed_from_double(m_radius * sceneScale),
        wl_fixed_from_double(m_exponent));
    kos_surface_shape_v1_set_enabled(m_shape,
        (m_enabled && effectivelyShown(m_target)) ? 1 : 0);

    if (shapeVersion(m_shape) >= KOS_SURFACE_SHAPE_V1_SET_SCRIM_SINCE_VERSION) {
        kos_surface_shape_v1_set_scrim(m_shape,
            (m_scrimEnabled && effectivelyShown(m_target)) ? 1 : 0,
            m_scrimTint,
            wl_fixed_from_double(m_scrimCap),
            wl_fixed_from_double(std::min(m_scrimDecay, 1.0)));
    }

    if (shapeVersion(m_shape) >= KOS_SURFACE_SHAPE_V1_SET_MATERIAL_SINCE_VERSION) {
        kos_surface_shape_v1_set_material(m_shape, m_effectType, m_material);
        kos_surface_shape_v1_set_blur_sigma(m_shape, wl_fixed_from_double(m_blurSigma));
        kos_surface_shape_v1_set_tint(m_shape, m_tintMode,
            wl_fixed_from_double(m_tintColor.redF()),
            wl_fixed_from_double(m_tintColor.greenF()),
            wl_fixed_from_double(m_tintColor.blueF()),
            wl_fixed_from_double(m_tintOpacity));
        kos_surface_shape_v1_set_material_opacity(m_shape, wl_fixed_from_double(m_materialOpacity));
    }

    if (shapeVersion(m_shape) >= KOS_SURFACE_SHAPE_V1_SET_POINTER_EFFECTS_SINCE_VERSION) {
        kos_surface_shape_v1_set_pointer_effects(m_shape, static_cast<uint32_t>(m_pointerEffects));
    }
}

void SurfaceShape::releaseShape()
{
    if (m_shape) {
        const bool transaction = shapeVersion(m_shape) >= 8;
        kos_surface_shape_v1_destroy(m_shape);
        auto *manager = ShapeProtocol::instance().manager();
        if (transaction && manager && m_surface) {
            kos_surface_shape_manager_v1_commit(manager, m_surface);
            if (m_target) {
                m_target->update();
            } else if (m_window) {
                m_window->update();
            }
        }
        m_shape = nullptr;
        Q_EMIT activeChanged();
    }
    m_surface = nullptr;
}

#include "surfaceshape.moc"
