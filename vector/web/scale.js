// Screen pixels per ground metre at zoom 0, at the latitude of the map.
const LAT = -15.796;
export const PX_PER_M = 512 / (40075016.686 * Math.cos((LAT * Math.PI) / 180));
