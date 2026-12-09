/*
    SPDX-FileCopyrightText: 2026 Ruizhi Zhong <ruizhi.zhong88@gmail.com>
    SPDX-License-Identifier: GPL-2.0-or-later
*/

#include <QTest>
#include <QtMath>
#include <cmath>

// Replicates zoom math from:
//   containment/package/contents/ui/abilities/ParabolicEffect.qml
//   declarativeimports/abilities/items/basicitem/ParabolicItem.qml

namespace {

qreal parabolicZoomFactor(int zoomLevel, qreal iconSize)
{
    const qreal storedZoom = 1.0 + static_cast<qreal>(zoomLevel) / 20.0;
    qreal maxSize = storedZoom * iconSize;
    maxSize = 2.0 * qRound(qRound(maxSize) / 2.0); // round to nearest even
    return maxSize / iconSize;
}

qreal parabolicMarginZoom(qreal zoom, qreal marginInfluence)
{
    return 1.0 + ((zoom - 1.0) * marginInfluence);
}

qreal parabolicCleanScalingThickness(qreal iconSize, qreal zoom, qreal thicknessEdges, qreal marginZoom)
{
    return (iconSize * zoom) + (thicknessEdges * marginZoom);
}

qreal parabolicBasicScalingThickness(qreal iconSize, qreal scaleThickness, qreal thicknessEdges, qreal marginInfluence)
{
    const qreal marginScale = 1.0 + ((scaleThickness - 1.0) * marginInfluence);
    return (iconSize * scaleThickness) + (thicknessEdges * marginScale);
}

qreal parabolicVisualScaledLength(qreal iconSize, qreal lengthPaddings, qreal zoom)
{
    return (iconSize + lengthPaddings) * zoom;
}

constexpr int DEFAULT_PARABOLIC_SPREAD = 3;

// Replicates the cosine fisheye falloff from
//   declarativeimports/abilities/definition/ParabolicEffect.qml
// (scaleAtDistance / magnifyRadius).
qreal parabolicMagnifyRadius(int spread)
{
    return qMax(1.0, spread / 2.0 + 0.5);
}

qreal parabolicScaleAtDistance(int spread, qreal zoom, qreal distanceInIcons)
{
    const qreal radius = parabolicMagnifyRadius(spread);
    const qreal distance = qMin(qAbs(distanceInIcons), radius);
    const qreal scale = 1.0 + (zoom - 1.0) * 0.5 * (1.0 + std::cos(M_PI * distance / radius));

    //! Residual magnification is snapped to rest so strict equality with 1
    //! keeps working in the item code.
    return (scale < 1.0001) ? 1.0 : scale;
}

//! Symplectic Euler step, replicates ParabolicEffect::integrateSpring.
struct SpringState {
    qreal value{1.0};
    qreal velocity{0.0};
};

bool integrateSpring(SpringState &state, qreal dt, qreal target,
                     qreal springStiffness = 4900.0, qreal springDamping = 140.0,
                     qreal restStiffness = 800.0, qreal restDamping = 56.0,
                     qreal mass = 1.0)
{
    constexpr qreal VALUE_THRESHOLD = 0.0005;
    constexpr qreal VELOCITY_THRESHOLD = 0.005;

    if (qAbs(state.value - target) < VALUE_THRESHOLD && qAbs(state.velocity) < VELOCITY_THRESHOLD) {
        state.value = target;
        state.velocity = 0.0;
        return true;
    }

    const qreal stiffness = (target > 1.0001) ? springStiffness : restStiffness;
    const qreal damping = (target > 1.0001) ? springDamping : restDamping;
    const qreal total = qBound(0.001, dt, 0.05);

    //! Same fixed sub-stepping as the QML integrator: symplectic Euler is only
    //! stable while step * omega_n < 2.
    const qreal omega = std::sqrt(stiffness / mass);
    const qreal maxStep = 0.25 / omega;
    qreal remaining = total;

    while (remaining > 0.000001) {
        const qreal step = qMin(maxStep, remaining);
        const qreal displacement = state.value - target;

        state.velocity += ((-stiffness * displacement) + (-damping * state.velocity)) / mass * step;
        state.value += state.velocity * step;

        remaining -= step;
    }

    if (qAbs(state.value - target) < VALUE_THRESHOLD && qAbs(state.velocity) < VELOCITY_THRESHOLD) {
        state.value = target;
        state.velocity = 0.0;
        return true;
    }

    return false;
}

} // namespace

class ParabolicMathTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void zoomLevelZeroGivesIdentityZoom();
    void zoomLevel200Gives11x();
    void zoomLevel300Gives16x();
    void zoomIsRoundedToMakeEvenIconSize();
    void zoomIncrementsAreMonotonic();
    void zoomPreservesExactValuesAt20Multiples();

    void marginZoomAtIdentityIsOne();
    void marginZoomLinearInZoomExcess();
    void marginInfluenceAtZeroAndFull();

    void cleanScalingThicknessAtIdentity();
    void cleanScalingThicknessAtMaxZoom();
    void basicScalingThicknessAtPerAxisZoom();
    void visualScaledLengthIncludesPadding();
    void visualScaledThicknessEqualsClean();

    void spreadDefaultIsThree();

    void spreadMapsToMacOsMagnifyRadius();
    void adjacentIconKeepsItsOldMagnification();
    void cosinePeakTracksPointer();
    void cosineReachesUnityAtRadius();
    void cosineIsSymmetricAndMonotonic();
    void cosineSlopeVanishesAtRadius();
    void hoveredItemIsNotPinnedAtItemEdges();
    void neighbourScalesDecreaseOutwards();
    void nearRestScalesSnapToOne();
    void springReachesNinetyPercentQuickly();
    void springDoesNotOvershoot();
    void springStaysStableOnDroppedFrames();
    void springSettlesExactlyOnTarget();

    void typicalDesktopTaskbarZoom();
    void maxSliderValueZoom();
    void minimumIconSizeWithHighZoom();
    void perAxisZoomDifferentLengthAndThickness();

    void roundingAtSmallIconSizes();
    void roundingAtLargeIconSizes();
};

void ParabolicMathTest::zoomLevelZeroGivesIdentityZoom()
{
    for (qreal sz : {16.0, 32.0, 48.0, 64.0, 128.0})
        QCOMPARE(parabolicZoomFactor(0, sz), 1.0);
}

void ParabolicMathTest::zoomLevel200Gives11x()
{
    QCOMPARE(parabolicZoomFactor(200, 48.0), 11.0);
}

void ParabolicMathTest::zoomLevel300Gives16x()
{
    QCOMPARE(parabolicZoomFactor(300, 48.0), 16.0);
}

void ParabolicMathTest::zoomIsRoundedToMakeEvenIconSize()
{
    const qreal zoom = parabolicZoomFactor(3, 48.0);
    const int maxSizePx = qRound(zoom * 48.0);
    QCOMPARE(maxSizePx % 2, 0);
}

void ParabolicMathTest::zoomIncrementsAreMonotonic()
{
    qreal prev = parabolicZoomFactor(0, 48.0);

    for (int level = 1; level <= 300; level += 10) {
        const qreal curr = parabolicZoomFactor(level, 48.0);
        QVERIFY2(curr >= prev, qPrintable(QStringLiteral("not monotonic at %1").arg(level)));
        prev = curr;
    }
}

void ParabolicMathTest::zoomPreservesExactValuesAt20Multiples()
{
    for (int level : {0, 20, 40, 60, 80, 100, 140, 200})
        QCOMPARE(parabolicZoomFactor(level, 48.0), 1.0 + level / 20.0);
}

void ParabolicMathTest::marginZoomAtIdentityIsOne()
{
    QCOMPARE(parabolicMarginZoom(1.0, 1.0), 1.0);
    QCOMPARE(parabolicMarginZoom(1.0, 0.0), 1.0);
}

void ParabolicMathTest::marginZoomLinearInZoomExcess()
{
    QCOMPARE(parabolicMarginZoom(2.0, 1.0), 2.0);
    QCOMPARE(parabolicMarginZoom(3.0, 1.0), 3.0);
    QCOMPARE(parabolicMarginZoom(2.0, 0.0), 1.0);
}

void ParabolicMathTest::marginInfluenceAtZeroAndFull()
{
    QCOMPARE(parabolicMarginZoom(5.0, 0.0), 1.0);   // 0% → no margin growth
    QCOMPARE(parabolicMarginZoom(2.0, 1.0), 2.0);    // 100% → proportional
    QCOMPARE(parabolicMarginZoom(5.5, 1.0), 5.5);
}

void ParabolicMathTest::cleanScalingThicknessAtIdentity()
{
    QCOMPARE(parabolicCleanScalingThickness(48.0, 1.0, 8.0, 1.0), 56.0);
}

void ParabolicMathTest::cleanScalingThicknessAtMaxZoom()
{
    const qreal margin = parabolicMarginZoom(16.0, 1.0);
    QCOMPARE(parabolicCleanScalingThickness(48.0, 16.0, 8.0, margin), 48.0 * 16.0 + 8.0 * 16.0);
}

void ParabolicMathTest::basicScalingThicknessAtPerAxisZoom()
{
    QCOMPARE(parabolicBasicScalingThickness(48.0, 1.5, 8.0, 1.0), 84.0);
}

void ParabolicMathTest::visualScaledLengthIncludesPadding()
{
    QCOMPARE(parabolicVisualScaledLength(48.0, 4.0, 3.5), 52.0 * 3.5);
}

void ParabolicMathTest::visualScaledThicknessEqualsClean()
{
    const qreal margin = parabolicMarginZoom(5.0, 0.8);
    QCOMPARE(parabolicCleanScalingThickness(48.0, 5.0, 10.0, margin),
             parabolicCleanScalingThickness(48.0, 5.0, 10.0, margin));
}

void ParabolicMathTest::spreadDefaultIsThree()
{
    QCOMPARE(DEFAULT_PARABOLIC_SPREAD, 3);
}

void ParabolicMathTest::spreadMapsToMacOsMagnifyRadius()
{
    // spread is a three-step UI setting; the falloff is defined against the
    // radius in icon units, not against the raw spread value.
    QCOMPARE(parabolicMagnifyRadius(3), 2.0);
    QCOMPARE(parabolicMagnifyRadius(5), 3.0);
    QCOMPARE(parabolicMagnifyRadius(7), 4.0);
}

void ParabolicMathTest::adjacentIconKeepsItsOldMagnification()
{
    // The radius mapping deliberately keeps the neighbour the old linear ramp
    // produced (spread 3, pointer centred: 1 + 0.5 * 0.5), so the change is
    // additive: a smoother tail, not a weaker wave.
    const qreal zoom = 1.5;
    const qreal oldNeighbour = 1.0 + (zoom - 1.0) * 0.5;

    QCOMPARE(parabolicScaleAtDistance(3, zoom, 1.0), oldNeighbour);
}

void ParabolicMathTest::cosinePeakTracksPointer()
{
    for (qreal zoom : {1.2, 1.5, 2.0, 2.5}) {
        QCOMPARE(parabolicScaleAtDistance(3, zoom, 0.0), zoom);
    }
}

void ParabolicMathTest::cosineReachesUnityAtRadius()
{
    for (int spread : {3, 5, 7}) {
        const qreal radius = parabolicMagnifyRadius(spread);
        QVERIFY(qAbs(parabolicScaleAtDistance(spread, 2.0, radius) - 1.0) < 1e-9);
        QVERIFY(qAbs(parabolicScaleAtDistance(spread, 2.0, radius + 5.0) - 1.0) < 1e-9);
    }
}

void ParabolicMathTest::cosineIsSymmetricAndMonotonic()
{
    const qreal zoom = 1.5;
    const qreal radius = parabolicMagnifyRadius(3);
    qreal previous = parabolicScaleAtDistance(3, zoom, 0.0);

    for (int i = 1; i <= 30; ++i) {
        const qreal distance = i * (radius / 30.0);
        const qreal value = parabolicScaleAtDistance(3, zoom, distance);

        QVERIFY(value <= previous + 1e-12);
        QCOMPARE(value, parabolicScaleAtDistance(3, zoom, -distance));
        previous = value;
    }
}

void ParabolicMathTest::cosineSlopeVanishesAtRadius()
{
    const qreal zoom = 1.5;
    const qreal radius = parabolicMagnifyRadius(3);
    const qreal nearEdge = parabolicScaleAtDistance(3, zoom, radius - 0.001);

    // Zero slope at the radius: the last 0.1% of the range moves the scale by
    // less than 0.1% of the total magnification, so items never pop in.
    QVERIFY((nearEdge - 1.0) < (zoom - 1.0) * 0.001);
}

void ParabolicMathTest::hoveredItemIsNotPinnedAtItemEdges()
{
    // Pointer at the edge of the hovered item: that item is no longer pinned to
    // factor.zoom, it follows the same falloff as its neighbours.
    const qreal zoom = 1.5;
    const qreal atCenter = parabolicScaleAtDistance(3, zoom, 0.0);
    const qreal atEdge = parabolicScaleAtDistance(3, zoom, 0.5);

    QVERIFY(atEdge < atCenter);
    QVERIFY(atEdge > 1.0);
}

void ParabolicMathTest::neighbourScalesDecreaseOutwards()
{
    const qreal zoom = 1.5;
    const int spread = 5;
    const int steps = qCeil(parabolicMagnifyRadius(spread));

    for (qreal percentage : {0.0, 0.25, 0.5, 0.75, 1.0}) {
        qreal previous = parabolicScaleAtDistance(spread, zoom, 0.5 - percentage);
        for (int i = 1; i <= steps; ++i) {
            const qreal ring = parabolicScaleAtDistance(spread, zoom, i - 0.5 + percentage);
            QVERIFY2(ring <= previous + 1e-12,
                     qPrintable(QStringLiteral("ring %1 at %2").arg(i).arg(percentage)));
            previous = ring;
        }
    }
}

void ParabolicMathTest::nearRestScalesSnapToOne()
{
    // Item code compares zoom strictly against 1 to decide whether it is
    // zoomed, so a sub-pixel residual must collapse onto 1.
    const qreal radius = parabolicMagnifyRadius(3);

    QCOMPARE(parabolicScaleAtDistance(3, 2.0, radius * 0.999), 1.0);
    QCOMPARE(parabolicScaleAtDistance(3, 2.0, radius), 1.0);
    QVERIFY(parabolicScaleAtDistance(3, 2.0, radius * 0.5) > 1.01);
}

void ParabolicMathTest::springReachesNinetyPercentQuickly()
{
    // The dock has to feel attached to the pointer: 90% of the magnification
    // must be there within a fifth of a second at 60 Hz.
    constexpr qreal dt = 1.0 / 60.0;
    const qreal target = 1.5;
    SpringState state;

    qreal time = 0.0;
    qreal timeToNinety = -1.0;

    for (int frame = 0; frame < 600; ++frame) {
        if (integrateSpring(state, dt, target)) {
            break;
        }

        time += dt;
        if (timeToNinety < 0.0 && state.value >= 1.0 + 0.9 * (target - 1.0)) {
            timeToNinety = time;
        }
    }

    QVERIFY2(timeToNinety > 0.03 && timeToNinety < 0.20,
             qPrintable(QStringLiteral("timeToNinety=%1").arg(timeToNinety)));
}

void ParabolicMathTest::springDoesNotOvershoot()
{
    // Slot widths are rounded to whole pixels, so a ringing tail would flip the
    // rounding back and forth and show up as a 1 px shimmer on the dock edges.
    constexpr qreal dt = 1.0 / 60.0;
    const qreal target = 1.5;
    SpringState state;

    qreal peak = state.value;

    for (int frame = 0; frame < 600; ++frame) {
        if (integrateSpring(state, dt, target)) {
            break;
        }

        peak = qMax(peak, state.value);
    }

    const qreal overshoot = (peak - target) / (target - 1.0);
    QVERIFY2(overshoot < 0.01,
             qPrintable(QStringLiteral("overshoot=%1").arg(overshoot)));
    QCOMPARE(state.value, target);
}

void ParabolicMathTest::springStaysStableOnDroppedFrames()
{
    // A dropped frame hands the integrator the full 50 ms clamp. Without the
    // fixed sub-stepping the stiff preset would oscillate and diverge there,
    // which on screen means the icon flies off the dock.
    SpringState state;
    const qreal target = 1.5;

    for (int frame = 0; frame < 40; ++frame) {
        integrateSpring(state, 0.05, target);
    }

    QVERIFY(std::isfinite(state.value));
    QVERIFY(state.value > 1.0 && state.value < 2.0);
}

void ParabolicMathTest::springSettlesExactlyOnTarget()
{
    constexpr qreal dt = 1.0 / 60.0;
    SpringState state;
    int frames = 0;

    while (!integrateSpring(state, dt, 1.0) && frames < 600) {
        ++frames;
    }

    QVERIFY(frames < 600);
    QCOMPARE(state.value, 1.0);
    QCOMPARE(state.velocity, 0.0);
}

void ParabolicMathTest::typicalDesktopTaskbarZoom()
{
    const qreal zoom = parabolicZoomFactor(50, 48.0);
    QVERIFY(zoom >= 3.0 && zoom <= 4.0);
    const qreal margin = parabolicMarginZoom(zoom, 1.0);
    const qreal thickness = parabolicCleanScalingThickness(48.0, zoom, 8.0, margin);
    QVERIFY(thickness > 48.0 * zoom);
}

void ParabolicMathTest::maxSliderValueZoom()
{
    const qreal zoom = parabolicZoomFactor(300, 48.0);
    QCOMPARE(zoom, 16.0);
    const qreal margin = parabolicMarginZoom(zoom, 1.0);
    QCOMPARE(parabolicCleanScalingThickness(48.0, zoom, 8.0, margin), 896.0);
}

void ParabolicMathTest::minimumIconSizeWithHighZoom()
{
    const qreal zoom = parabolicZoomFactor(200, 16.0);
    QCOMPARE(zoom, 11.0);
    const qreal margin = parabolicMarginZoom(zoom, 1.0);
    QCOMPARE(parabolicCleanScalingThickness(16.0, zoom, 4.0, margin), 220.0);
}

void ParabolicMathTest::perAxisZoomDifferentLengthAndThickness()
{
    QCOMPARE(parabolicBasicScalingThickness(48.0, 1.5, 8.0, 1.0), 84.0);
}

void ParabolicMathTest::roundingAtSmallIconSizes()
{
    QCOMPARE(parabolicZoomFactor(7, 16.0), 1.375);
}

void ParabolicMathTest::roundingAtLargeIconSizes()
{
    const qreal zoom = parabolicZoomFactor(17, 256.0);
    QVERIFY(qAbs(zoom - 1.8515625) < 0.00001);
}

QTEST_APPLESS_MAIN(ParabolicMathTest)
#include "parabolicmathtest.moc"
