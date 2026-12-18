// DeviceAiming.swift
// Works out what the phone's camera is pointing at inside a scanned room. While scanning you aim
// the phone at a light or switch and tap "Mark Device"; this finds the spot on the wall, ceiling,
// floor or furniture that the camera is looking at, so the device gets a real 3D position.
//
// The idea is a "ray": an imaginary straight line from the camera, going the way it points.
// We find the first scanned thing that line runs into.

import Foundation

public enum DeviceAiming {
    /// Rays that travel further than this (metres) are treated as hitting nothing; it stops a ray that
    /// escapes through a doorway from "landing" on the floor far outside the room.
    public static let maximumDistance = 12.0

    /// The first point a ray meets in a scanned room, or nil if it meets nothing (or no walls are scanned yet).
    /// `origin` is the camera's position and `direction` the way it looks, both in the scan's coordinates
    /// (x and z across the floor, y up). `direction` does not need to be length 1.
    public static func hit(from origin: Point3, direction: Point3, in room: ScanRoom) -> Point3? {
        let length = (direction.x * direction.x + direction.y * direction.y + direction.z * direction.z).squareRoot()
        let walls = room.surfaces.filter { $0.category == .wall }
        guard length > 1e-9, !walls.isEmpty else { return nil }
        let o = [origin.x, origin.y, origin.z]
        let d = [direction.x / length, direction.y / length, direction.z / length]

        // Distances along the ray to everything it runs into.
        var distances: [Double] = []
        // Walls are treated as thin boxes, furniture as the boxes RoomPlan measured.
        for wall in walls where wall.dimensions.count >= 2 {
            let depth = wall.dimensions.count >= 3 ? wall.dimensions[2] : 0
            if let t = distanceToBox(o, d, transform: wall.transform, size: [wall.dimensions[0], wall.dimensions[1], max(depth, 0.02)]) {
                distances.append(t)
            }
        }
        for object in room.objects where object.dimensions.count >= 3 {
            if let t = distanceToBox(o, d, transform: object.transform, size: object.dimensions) { distances.append(t) }
        }
        // The floor, and the ceiling at the top of the tallest wall, are flat planes at a fixed height.
        let floorY = ScanImporter.floorHeight(of: room)
        let ceilingY = floorY + (walls.compactMap { $0.dimensions.count >= 2 ? $0.dimensions[1] : nil }.max() ?? 2.4)
        for planeY in [floorY, ceilingY] where abs(d[1]) > 1e-9 {
            let t = (planeY - o[1]) / d[1]
            if t > 0 { distances.append(t) }
        }

        guard let nearest = distances.min(), nearest <= maximumDistance else { return nil }
        return Point3(o[0] + d[0] * nearest, o[1] + d[1] * nearest, o[2] + d[2] * nearest)
    }

    /// How far along a ray a box is first met, or nil if the ray misses it or starts inside it.
    /// The box is described the way RoomPlan does: a 16-number transform (its centre and which way it is turned) and its size.
    private static func distanceToBox(_ o: [Double], _ d: [Double], transform m: [Double], size: [Double]) -> Double? {
        guard m.count == 16 else { return nil }
        let center = [m[12], m[13], m[14]]
        var enter = -Double.infinity, leave = Double.infinity
        // Check the box one direction at a time (its width, height, then depth). Along each, the ray is inside the
        // box between two distances; it hits the box only if those three stretches overlap. This is the "slab test".
        for axis in 0..<3 {
            let a = [m[axis * 4], m[axis * 4 + 1], m[axis * 4 + 2]]           // the box's own axis, in room coordinates
            let start = (0..<3).reduce(0.0) { $0 + (o[$1] - center[$1]) * a[$1] }   // ray start measured along that axis
            let speed = (0..<3).reduce(0.0) { $0 + d[$1] * a[$1] }                  // how fast the ray moves along it
            let half = size[axis] / 2
            if abs(speed) < 1e-9 {
                if abs(start) > half { return nil }       // moving parallel to this pair of faces, and outside them
                continue
            }
            let t1 = (-half - start) / speed, t2 = (half - start) / speed
            enter = max(enter, min(t1, t2))
            leave = min(leave, max(t1, t2))
        }
        return enter <= leave && enter > 0 ? enter : nil
    }
}
