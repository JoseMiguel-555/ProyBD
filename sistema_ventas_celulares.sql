-- phpMyAdmin SQL Dump
-- version 5.2.1
-- https://www.phpmyadmin.net/
--
-- Servidor: 127.0.0.1
-- Tiempo de generación: 13-11-2025 a las 00:47:24
-- Versión del servidor: 10.4.32-MariaDB
-- Versión de PHP: 8.2.12

SET SQL_MODE = "NO_AUTO_VALUE_ON_ZERO";
START TRANSACTION;
SET time_zone = "+00:00";


/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!40101 SET NAMES utf8mb4 */;

--
-- Base de datos: `sistema_ventas_celulares`
--

DELIMITER $$
--
-- Procedimientos
--
CREATE DEFINER=`root`@`localhost` PROCEDURE `p_ActualizarInventario` (IN `p_id_producto` INT, IN `p_cantidad` INT, IN `p_operacion` ENUM('agregar','quitar'))   BEGIN
    DECLARE v_stock_actual INT;
    
    -- Obtener stock actual
    SELECT stock INTO v_stock_actual
    FROM PRODUCTOS 
    WHERE id_producto = p_id_producto;
    
    -- Validar que el producto existe
    IF v_stock_actual IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Producto no encontrado';
    END IF;
    
    -- Actualizar stock según operación
    IF p_operacion = 'agregar' THEN
        UPDATE PRODUCTOS 
        SET stock = stock + p_cantidad 
        WHERE id_producto = p_id_producto;
        
    ELSEIF p_operacion = 'quitar' THEN
        IF v_stock_actual >= p_cantidad THEN
            UPDATE PRODUCTOS 
            SET stock = stock - p_cantidad 
            WHERE id_producto = p_id_producto;
        ELSE
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Stock insuficiente';
        END IF;
    END IF;
    
    SELECT 
        p_id_producto AS id_producto,
        p_operacion AS operacion,
        v_stock_actual AS stock_anterior,
        (SELECT stock FROM PRODUCTOS WHERE id_producto = p_id_producto) AS stock_nuevo;
        
END$$

CREATE DEFINER=`root`@`localhost` PROCEDURE `p_GenerarReporteVentas` (IN `p_mes` INT, IN `p_anio` INT)   BEGIN
    DECLARE v_total_ventas DECIMAL(10,2) DEFAULT 0;
    DECLARE v_ventas_realizadas INT DEFAULT 0;
    DECLARE v_producto_mas_vendido VARCHAR(100);
    DECLARE v_cantidad_vendida INT DEFAULT 0;
    DECLARE v_finished INT DEFAULT 0;
    
    -- Variables para el cursor
    DECLARE v_nombre_producto VARCHAR(100);
    DECLARE v_total_vendido INT;
    
    -- Cursor para productos más vendidos
    DECLARE cur_productos CURSOR FOR 
    SELECT 
        p.nombre,
        SUM(dv.cantidad) as total_vendido
    FROM DETALLE_VENTA dv
    JOIN PRODUCTOS p ON dv.id_producto = p.id_producto
    JOIN VENTAS v ON dv.id_venta = v.id_venta
    WHERE MONTH(v.fecha_venta) = p_mes AND YEAR(v.fecha_venta) = p_anio
    GROUP BY p.id_producto, p.nombre
    ORDER BY total_vendido DESC;
    
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_finished = 1;
    
    -- Calcular total de ventas y cantidad
    SELECT COALESCE(SUM(total), 0), COUNT(*)
    INTO v_total_ventas, v_ventas_realizadas
    FROM VENTAS
    WHERE MONTH(fecha_venta) = p_mes AND YEAR(fecha_venta) = p_anio
    AND estado = 'completada';
    
    -- Encontrar producto más vendido usando cursor
    OPEN cur_productos;
    FETCH cur_productos INTO v_nombre_producto, v_total_vendido;
    IF v_finished = 0 THEN
        SET v_producto_mas_vendido = v_nombre_producto;
        SET v_cantidad_vendida = v_total_vendido;
    END IF;
    CLOSE cur_productos;
    
    -- Retornar resultados
    SELECT 
        v_total_ventas AS total_ventas_mes,
        v_ventas_realizadas AS cantidad_ventas,
        v_producto_mas_vendido AS producto_mas_vendido,
        v_cantidad_vendida AS cantidad_producto_top;
        
END$$

CREATE DEFINER=`root`@`localhost` PROCEDURE `p_RealizarVenta` (IN `p_id_cliente` INT, IN `p_detalles` JSON)   BEGIN
    DECLARE v_id_venta INT;
    DECLARE v_total DECIMAL(10,2) DEFAULT 0;
    DECLARE v_finished INT DEFAULT 0;
    
    -- Variables para el cursor
    DECLARE v_id_producto INT;
    DECLARE v_cantidad INT;
    DECLARE v_precio_unitario DECIMAL(10,2);
    DECLARE v_subtotal DECIMAL(10,2);
    DECLARE v_stock_actual INT;
    
    -- Cursor para procesar los detalles de venta
    DECLARE cur_detalles CURSOR FOR 
    SELECT 
        JSON_VALUE(p_detalles, CONCAT('$[', idx, '].id_producto')) AS id_producto,
        JSON_VALUE(p_detalles, CONCAT('$[', idx, '].cantidad')) AS cantidad
    FROM (
        SELECT 0 AS idx UNION SELECT 1 UNION SELECT 2 UNION SELECT 3 UNION SELECT 4
    ) indexes
    WHERE JSON_EXISTS(p_detalles, CONCAT('$[', idx, ']'));
    
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_finished = 1;
    
    -- Iniciar transacción
    START TRANSACTION;
    
    -- Crear la venta
    INSERT INTO VENTAS (id_cliente, fecha_venta, estado)
    VALUES (p_id_cliente, NOW(), 'pendiente');
    
    SET v_id_venta = LAST_INSERT_ID();
    
    -- Abrir cursor y procesar detalles
    OPEN cur_detalles;
    
    get_detalles: LOOP
        FETCH cur_detalles INTO v_id_producto, v_cantidad;
        IF v_finished = 1 THEN
            LEAVE get_detalles;
        END IF;
        
        -- Verificar stock
        SELECT stock, precio INTO v_stock_actual, v_precio_unitario
        FROM PRODUCTOS WHERE id_producto = v_id_producto;
        
        IF v_stock_actual >= v_cantidad THEN
            -- Calcular subtotal
            SET v_subtotal = v_precio_unitario * v_cantidad;
            SET v_total = v_total + v_subtotal;
            
            -- Insertar detalle
            INSERT INTO DETALLE_VENTA (id_venta, id_producto, cantidad, precio_unitario, subtotal)
            VALUES (v_id_venta, v_id_producto, v_cantidad, v_precio_unitario, v_subtotal);
            
            -- Actualizar stock
            UPDATE PRODUCTOS 
            SET stock = stock - v_cantidad 
            WHERE id_producto = v_id_producto;
        ELSE
            -- Rollback si no hay stock suficiente
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Stock insuficiente para el producto';
        END IF;
    END LOOP get_detalles;
    
    CLOSE cur_detalles;
    
    -- Actualizar total de la venta
    UPDATE VENTAS SET total = v_total, estado = 'completada' WHERE id_venta = v_id_venta;
    
    -- Confirmar transacción
    COMMIT;
    
    SELECT v_id_venta AS id_venta_generada, v_total AS total_venta;
    
END$$

DELIMITER ;

-- --------------------------------------------------------

--
-- Estructura de tabla para la tabla `auditoria_precios`
--

CREATE TABLE `auditoria_precios` (
  `id_auditoria` int(11) NOT NULL,
  `id_producto` int(11) DEFAULT NULL,
  `precio_anterior` decimal(10,2) DEFAULT NULL,
  `precio_nuevo` decimal(10,2) DEFAULT NULL,
  `fecha_cambio` datetime DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

-- --------------------------------------------------------

--
-- Estructura de tabla para la tabla `clientes`
--

CREATE TABLE `clientes` (
  `id_cliente` int(11) NOT NULL,
  `nombre` varchar(50) NOT NULL,
  `telefono` varchar(10) DEFAULT NULL,
  `direccion` text DEFAULT NULL,
  `fecha_registro` date DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

--
-- Volcado de datos para la tabla `clientes`
--

INSERT INTO `clientes` (`id_cliente`, `nombre`, `telefono`, `direccion`, `fecha_registro`) VALUES
(1, 'María González', '5512345678', 'Av. Reforma 123, CDMX', '2025-11-12'),
(2, 'Carlos López', '5523456789', 'Calle Juárez 456, Guadalajara', '2025-11-12'),
(3, 'Ana Martínez', '5534567890', 'Blvd. Díaz Ordaz 789, Monterrey', '2025-11-12'),
(4, 'Juan Pérez', '5511223344', 'Av. Principal 123', '2025-11-12'),
(5, 'Raúl López', '5512365432', 'San Nicolás', '2025-11-12');

-- --------------------------------------------------------

--
-- Estructura de tabla para la tabla `detalle_venta`
--

CREATE TABLE `detalle_venta` (
  `id_detalle` int(11) NOT NULL,
  `id_venta` int(11) DEFAULT NULL,
  `id_producto` int(11) DEFAULT NULL,
  `cantidad` int(11) NOT NULL,
  `precio_unitario` decimal(10,2) NOT NULL,
  `subtotal` decimal(10,2) NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

--
-- Volcado de datos para la tabla `detalle_venta`
--

INSERT INTO `detalle_venta` (`id_detalle`, `id_venta`, `id_producto`, `cantidad`, `precio_unitario`, `subtotal`) VALUES
(4, 3, 3, 5, 6999.00, 34995.00),
(5, 4, 7, 1, 6000.00, 6000.00),
(6, 4, 6, 1, 21999.00, 21999.00);

--
-- Disparadores `detalle_venta`
--
DELIMITER $$
CREATE TRIGGER `tg_CalcularSubtotal` BEFORE INSERT ON `detalle_venta` FOR EACH ROW BEGIN
    -- Calcular automáticamente el subtotal
    SET NEW.subtotal = NEW.cantidad * NEW.precio_unitario;
END
$$
DELIMITER ;

-- --------------------------------------------------------

--
-- Estructura de tabla para la tabla `productos`
--

CREATE TABLE `productos` (
  `id_producto` int(11) NOT NULL,
  `nombre` varchar(100) NOT NULL,
  `marca` varchar(50) DEFAULT NULL,
  `precio` decimal(10,2) NOT NULL,
  `stock` int(11) DEFAULT 0,
  `descripcion` text DEFAULT NULL,
  `id_proveedor` int(11) DEFAULT NULL,
  `fecha_ingreso` date DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

--
-- Volcado de datos para la tabla `productos`
--

INSERT INTO `productos` (`id_producto`, `nombre`, `marca`, `precio`, `stock`, `descripcion`, `id_proveedor`, `fecha_ingreso`) VALUES
(1, 'iPhone 15 Pro', 'Apple', 24999.99, 8, '256GB, Titanio, Cámara 48MP', 1, '2025-11-12'),
(2, 'Samsung Galaxy S23', 'Samsung', 18999.50, 20, '128GB, Snapdragon 8 Gen 2', 2, '2025-11-12'),
(3, 'Xiaomi Redmi Note 12', 'Xiaomi', 6999.00, 20, '128GB, 6.67\" AMOLED', 3, '2025-11-12'),
(4, 'iPhone 14', 'Apple', 17999.00, 5, '128GB, Chip A15 Bionic', 1, '2025-11-12'),
(5, 'Samsung Galaxy A54', 'Samsung', 8999.00, 20, '128GB, 5G, Cámara 50MP', 2, '2025-11-12'),
(6, 'Samsung Galaxy S24', 'Samsung', 21999.00, 12, '250GB, 5G, Cámara 40MP', 2, '2025-11-12'),
(7, 'Xiaomi POCO F7', 'Xiaomi', 6000.00, 5, '130GB, 7\" AMOLED', 3, '2025-11-12');

--
-- Disparadores `productos`
--
DELIMITER $$
CREATE TRIGGER `tg_AuditoriaPrecios` BEFORE UPDATE ON `productos` FOR EACH ROW BEGIN
    -- Registrar cambio de precio si es diferente
    IF OLD.precio <> NEW.precio THEN
        INSERT INTO auditoria_precios (id_producto, precio_anterior, precio_nuevo, fecha_cambio)
        VALUES (OLD.id_producto, OLD.precio, NEW.precio, NOW());
    END IF;
END
$$
DELIMITER ;

-- --------------------------------------------------------

--
-- Estructura de tabla para la tabla `proveedores`
--

CREATE TABLE `proveedores` (
  `id_proveedor` int(11) NOT NULL,
  `nombre` varchar(50) NOT NULL,
  `telefono` varchar(10) DEFAULT NULL,
  `email` varchar(100) DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

--
-- Volcado de datos para la tabla `proveedores`
--

INSERT INTO `proveedores` (`id_proveedor`, `nombre`, `telefono`, `email`) VALUES
(1, 'Apple Inc.', '5551002000', 'ventas@apple.com'),
(2, 'Samsung México', '5553004000', 'contacto@samsung.com'),
(3, 'Xiaomi Distribuidor', '5555006000', 'info@xiaomi.com');

-- --------------------------------------------------------

--
-- Estructura de tabla para la tabla `ventas`
--

CREATE TABLE `ventas` (
  `id_venta` int(11) NOT NULL,
  `id_cliente` int(11) DEFAULT NULL,
  `fecha_venta` datetime DEFAULT NULL,
  `total` decimal(10,2) DEFAULT 0.00,
  `estado` enum('pendiente','completada','cancelada') DEFAULT 'pendiente'
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

--
-- Volcado de datos para la tabla `ventas`
--

INSERT INTO `ventas` (`id_venta`, `id_cliente`, `fecha_venta`, `total`, `estado`) VALUES
(3, 2, '2025-11-12 16:57:39', 34995.00, 'completada'),
(4, 5, '2025-11-12 17:21:52', 27999.00, 'completada');

-- --------------------------------------------------------

--
-- Estructura Stand-in para la vista `vw_clientesactivos`
-- (Véase abajo para la vista actual)
--
CREATE TABLE `vw_clientesactivos` (
`id_cliente` int(11)
,`nombre` varchar(50)
,`telefono` varchar(10)
,`fecha_registro` date
,`total_compras` bigint(21)
,`total_gastado` decimal(32,2)
,`ultima_compra` datetime
,`categoria_cliente` varchar(9)
);

-- --------------------------------------------------------

--
-- Estructura Stand-in para la vista `vw_stockbajo`
-- (Véase abajo para la vista actual)
--
CREATE TABLE `vw_stockbajo` (
`id_producto` int(11)
,`nombre` varchar(100)
,`marca` varchar(50)
,`precio` decimal(10,2)
,`stock` int(11)
,`proveedor` varchar(50)
,`estado_stock` varchar(10)
);

-- --------------------------------------------------------

--
-- Estructura Stand-in para la vista `vw_ventaspormarca`
-- (Véase abajo para la vista actual)
--
CREATE TABLE `vw_ventaspormarca` (
`marca` varchar(50)
,`total_ventas` bigint(21)
,`total_productos_vendidos` decimal(32,0)
,`ingreso_total` decimal(32,2)
,`precio_promedio` decimal(14,6)
);

-- --------------------------------------------------------

--
-- Estructura para la vista `vw_clientesactivos`
--
DROP TABLE IF EXISTS `vw_clientesactivos`;

CREATE ALGORITHM=UNDEFINED DEFINER=`root`@`localhost` SQL SECURITY DEFINER VIEW `vw_clientesactivos`  AS SELECT `c`.`id_cliente` AS `id_cliente`, `c`.`nombre` AS `nombre`, `c`.`telefono` AS `telefono`, `c`.`fecha_registro` AS `fecha_registro`, count(`v`.`id_venta`) AS `total_compras`, sum(`v`.`total`) AS `total_gastado`, max(`v`.`fecha_venta`) AS `ultima_compra`, CASE WHEN count(`v`.`id_venta`) >= 5 THEN 'PREMIUM' WHEN count(`v`.`id_venta`) >= 3 THEN 'FRECUENTE' ELSE 'OCASIONAL' END AS `categoria_cliente` FROM (`clientes` `c` left join `ventas` `v` on(`c`.`id_cliente` = `v`.`id_cliente` and `v`.`estado` = 'completada')) GROUP BY `c`.`id_cliente`, `c`.`nombre`, `c`.`telefono`, `c`.`fecha_registro` HAVING `total_compras` > 0 ORDER BY sum(`v`.`total`) DESC ;

-- --------------------------------------------------------

--
-- Estructura para la vista `vw_stockbajo`
--
DROP TABLE IF EXISTS `vw_stockbajo`;

CREATE ALGORITHM=UNDEFINED DEFINER=`root`@`localhost` SQL SECURITY DEFINER VIEW `vw_stockbajo`  AS SELECT `p`.`id_producto` AS `id_producto`, `p`.`nombre` AS `nombre`, `p`.`marca` AS `marca`, `p`.`precio` AS `precio`, `p`.`stock` AS `stock`, `pr`.`nombre` AS `proveedor`, CASE WHEN `p`.`stock` = 0 THEN 'AGOTADO' WHEN `p`.`stock` <= 5 THEN 'CRÍTICO' WHEN `p`.`stock` <= 10 THEN 'BAJO' ELSE 'SUFICIENTE' END AS `estado_stock` FROM (`productos` `p` join `proveedores` `pr` on(`p`.`id_proveedor` = `pr`.`id_proveedor`)) WHERE `p`.`stock` <= 10 ORDER BY `p`.`stock` ASC ;

-- --------------------------------------------------------

--
-- Estructura para la vista `vw_ventaspormarca`
--
DROP TABLE IF EXISTS `vw_ventaspormarca`;

CREATE ALGORITHM=UNDEFINED DEFINER=`root`@`localhost` SQL SECURITY DEFINER VIEW `vw_ventaspormarca`  AS SELECT `p`.`marca` AS `marca`, count(distinct `v`.`id_venta`) AS `total_ventas`, sum(`dv`.`cantidad`) AS `total_productos_vendidos`, sum(`dv`.`subtotal`) AS `ingreso_total`, avg(`dv`.`precio_unitario`) AS `precio_promedio` FROM ((`detalle_venta` `dv` join `productos` `p` on(`dv`.`id_producto` = `p`.`id_producto`)) join `ventas` `v` on(`dv`.`id_venta` = `v`.`id_venta`)) WHERE `v`.`estado` = 'completada' GROUP BY `p`.`marca` ORDER BY sum(`dv`.`subtotal`) DESC ;

--
-- Índices para tablas volcadas
--

--
-- Indices de la tabla `auditoria_precios`
--
ALTER TABLE `auditoria_precios`
  ADD PRIMARY KEY (`id_auditoria`),
  ADD KEY `id_producto` (`id_producto`);

--
-- Indices de la tabla `clientes`
--
ALTER TABLE `clientes`
  ADD PRIMARY KEY (`id_cliente`);

--
-- Indices de la tabla `detalle_venta`
--
ALTER TABLE `detalle_venta`
  ADD PRIMARY KEY (`id_detalle`),
  ADD KEY `id_producto` (`id_producto`),
  ADD KEY `idx_detalle_venta` (`id_venta`);

--
-- Indices de la tabla `productos`
--
ALTER TABLE `productos`
  ADD PRIMARY KEY (`id_producto`),
  ADD KEY `idx_productos_marca` (`marca`),
  ADD KEY `idx_productos_proveedor` (`id_proveedor`);

--
-- Indices de la tabla `proveedores`
--
ALTER TABLE `proveedores`
  ADD PRIMARY KEY (`id_proveedor`);

--
-- Indices de la tabla `ventas`
--
ALTER TABLE `ventas`
  ADD PRIMARY KEY (`id_venta`),
  ADD KEY `idx_ventas_fecha` (`fecha_venta`),
  ADD KEY `idx_ventas_cliente` (`id_cliente`);

--
-- AUTO_INCREMENT de las tablas volcadas
--

--
-- AUTO_INCREMENT de la tabla `auditoria_precios`
--
ALTER TABLE `auditoria_precios`
  MODIFY `id_auditoria` int(11) NOT NULL AUTO_INCREMENT;

--
-- AUTO_INCREMENT de la tabla `clientes`
--
ALTER TABLE `clientes`
  MODIFY `id_cliente` int(11) NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=6;

--
-- AUTO_INCREMENT de la tabla `detalle_venta`
--
ALTER TABLE `detalle_venta`
  MODIFY `id_detalle` int(11) NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=7;

--
-- AUTO_INCREMENT de la tabla `productos`
--
ALTER TABLE `productos`
  MODIFY `id_producto` int(11) NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=8;

--
-- AUTO_INCREMENT de la tabla `proveedores`
--
ALTER TABLE `proveedores`
  MODIFY `id_proveedor` int(11) NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=4;

--
-- AUTO_INCREMENT de la tabla `ventas`
--
ALTER TABLE `ventas`
  MODIFY `id_venta` int(11) NOT NULL AUTO_INCREMENT, AUTO_INCREMENT=5;

--
-- Restricciones para tablas volcadas
--

--
-- Filtros para la tabla `auditoria_precios`
--
ALTER TABLE `auditoria_precios`
  ADD CONSTRAINT `auditoria_precios_ibfk_1` FOREIGN KEY (`id_producto`) REFERENCES `productos` (`id_producto`);

--
-- Filtros para la tabla `detalle_venta`
--
ALTER TABLE `detalle_venta`
  ADD CONSTRAINT `detalle_venta_ibfk_1` FOREIGN KEY (`id_venta`) REFERENCES `ventas` (`id_venta`),
  ADD CONSTRAINT `detalle_venta_ibfk_2` FOREIGN KEY (`id_producto`) REFERENCES `productos` (`id_producto`);

--
-- Filtros para la tabla `productos`
--
ALTER TABLE `productos`
  ADD CONSTRAINT `productos_ibfk_1` FOREIGN KEY (`id_proveedor`) REFERENCES `proveedores` (`id_proveedor`);

--
-- Filtros para la tabla `ventas`
--
ALTER TABLE `ventas`
  ADD CONSTRAINT `ventas_ibfk_1` FOREIGN KEY (`id_cliente`) REFERENCES `clientes` (`id_cliente`);
COMMIT;

/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
