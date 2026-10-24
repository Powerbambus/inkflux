// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Logical pixels per coord unit (1/100 mm) at zoom 1, assuming 96 pixels per
/// inch. The page is laid out at this scale; zoom multiplies it.
const double logicalPxPerCoord = 96 / 2540;
